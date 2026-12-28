package com.lontras.zhidi

import android.app.Application
import android.content.Intent
import android.net.Uri
import com.lontras.zhidi.core.*
import computer.iroh.IrohAndroid
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import java.util.concurrent.atomic.AtomicReference
import java.util.Locale

data class Question(val contact: Contact, val name: String?, val size: Long)
data class Screen(
    val ready: Boolean=false,
    val deviceName: String="",
    val peers: List<Peer> = emptyList(),
    val owner: Contact?=null,
    val items: List<Item> = emptyList(),
    val progress: Float?=null,
    val status: String="正在启动",
    val error: String?=null,
    val sending: Boolean=false,
    val joining: Boolean=false,
    val prompt: Question?=null,
    val invitation: Invite?=null,
    val paired: Int=0
)

class ZhidiApp: Application(), Events {
    val screen=MutableStateFlow(Screen())
    private val preferences by lazy { getSharedPreferences("settings", MODE_PRIVATE) }
    val language=MutableStateFlow(if (Locale.getDefault().language=="en") "en" else "zh")
    val customRelay=MutableStateFlow("")
    private val scope=CoroutineScope(SupervisorJob()+Dispatchers.IO)
    private lateinit var vault: LocalStore
    private lateinit var engine: Engine
    private val question=AtomicReference<CompletableDeferred<Boolean>?>()
    private var sending: Job?=null
    private var preparing: Job?=null
    @Volatile var visible=false
    @Volatile private var last=0L

    override fun onCreate() {
        super.onCreate()
        language.value=preferences.getString("language",language.value) ?: "zh"
        val savedRelay=preferences.getString("relay","") ?: ""
        customRelay.value=savedRelay
        setRelay(savedRelay)
        scope.launch {
            try {
                IrohAndroid.installAndroidContext(this@ZhidiApp)
                vault=LocalStore(this@ZhidiApp)
                val profile=vault.load()
                engine=Engine(scope,profile,this@ZhidiApp)
                engine.start()
                showProfile(profile)
                screen.update { it.copy(ready=true,status=ui("准备就绪","Ready")) }
            } catch (_: Exception) { error("无法启动连接服务，请确认网络可用后重新打开") }
        }
    }

    fun setLanguage(value:String) {
        val normalized=if(value=="en") "en" else "zh"
        language.value=normalized
        preferences.edit().putString("language",normalized).apply()
        screen.update { it.copy(status=localStatus(it.status)) }
    }
    fun updateRelay(url:String) {
        val clean=url.trim()
        customRelay.value=clean
        preferences.edit().putString("relay",clean).apply()
        setRelay(clean)
    }
    private fun ui(zh:String,en:String)=if(language.value=="en") en else zh
    private fun localStatus(message:String)=when {
        message == "正在启动" || message == "Starting" -> ui("正在启动","Starting")
        message == "准备就绪" || message == "Ready" -> ui("准备就绪","Ready")
        message == "点设备或亲友头像发送" || message == "Tap a device or friend to send" -> ui("点设备或亲友头像发送","Tap a device or friend to send")
        message == "未连接" || message == "Not connected" -> ui("未连接","Not connected")
        message == "正在连接对方" || message == "Connecting" -> ui("正在连接对方","Connecting")
        message == "账号已就绪" || message == "Account ready" -> ui("账号已就绪","Account ready")
        message == "等待超时" || message == "Timed out" -> ui("等待超时","Timed out")
        message == "未完成发送" || message == "Transfer incomplete" -> ui("未完成发送","Transfer incomplete")
        message == "已取消，可重新发送续传" || message == "Canceled; resend to resume" -> ui("已取消，可重新发送续传","Canceled; resend to resume")
        message.startsWith("已保存到下载 · ") -> ui(message,"Saved to Downloads · "+message.removePrefix("已保存到下载 · "))
        message == "接收中断，重新发送可续传" -> ui(message,"Transfer interrupted; resend to resume")
        else -> message
    }

    private fun showProfile(p: Profile) {
        screen.update { it.copy(deviceName=p.name,peers=p.peers,owner=p.account?.let { a -> Contact(a.id,a.name) }) }
    }
    fun renameDevice(newName: String) {
        if (!screen.value.ready) return
        scope.launch { runCatching { engine.rename(newName) } }
    }
    override fun store(profile: Profile) { vault.store(profile);showProfile(profile) }
    override fun status(message: String) { screen.update { it.copy(status=localStatus(message),progress=null) } }
    private fun error(text: String?) { screen.update { it.copy(error=text,progress=null) } }
    fun clearError() = error(null)
    private fun failure(e: Exception) {
        error(when (e) {
            is IllegalArgumentException -> e.message?.takeIf { msg -> msg.any { it.code in 0x4e00..0x9fff } }
            is SecurityException -> ui("原应用的临时读取权限已结束，请重新分享","Temporary file access expired. Please share again.")
            is TimeoutCancellationException -> ui("等待超时，请确认另一台设备仍在线","Timed out. Make sure the other device is online.")
            else -> null
        } ?: ui("操作未完成，请检查文件、网络和对方的连接状态","Action could not be completed. Check the file, network, and other device."))
    }
    override fun progress(name: String, bytes: Long, total: Long, route: String) {
        val now=android.os.SystemClock.elapsedRealtime()
        if (now-last<180 && bytes!=total) return
        last=now
        val label = if (language.value=="en") when(route) { "直连" -> "Direct"; "中继" -> "Relay"; "加密转发" -> "Encrypted relay"; else -> route } else route
        screen.update { it.copy(status="$label · $name",progress=bytes.toFloat()/total.coerceAtLeast(1)) }
    }
    override fun paired(peer: Peer) {
        screen.update { it.copy(paired=it.paired+1,status=ui("已添加 · ${peer.displayName}","Added · ${peer.displayName}"),invitation=null,error=null) }
    }
    override suspend fun approve(contact: Contact,file: String?,size: Long): Boolean {
        if (!visible) return false
        val deferred=CompletableDeferred<Boolean>()
        if (!question.compareAndSet(null,deferred)) return false
        screen.update { it.copy(prompt=Question(contact,file,size)) }
        return try { withTimeoutOrNull(35000) { deferred.await() }==true }
        finally {
            screen.update { it.copy(prompt=null) }
            question.compareAndSet(deferred,null)
        }
    }
    fun answer(accept: Boolean) { question.get()?.complete(accept) }
    override fun pendingFile(peer: Peer,name: String,size: Long): PendingFile {
        require(visible) { "请让对方打开直递后再发送" }
        return Download(this,peer,name,size)
    }
    fun addAccount(name: String, recovery: String) {
        if (!screen.value.ready) return
        scope.launch {
            try { engine.createAccount(name,recovery);status("账号已就绪") }
            catch (e:Exception) { failure(e) }
        }
    }
    fun recovery()=engine.profile.account?.recovery().orEmpty()
    fun invite(friend:Boolean) {
        if (screen.value.ready) {
            val data=engine.invite(friend)
            screen.update { it.copy(invitation=data) }
        }
    }
    fun dismiss() {
        if (screen.value.ready) engine.dismiss()
        screen.update { it.copy(invitation=null) }
    }
    fun join(code:String, friend:Boolean) {
        if (!screen.value.ready || screen.value.joining) return
        screen.update { it.copy(joining=true,status="正在连接对方",error=null) }
        scope.launch {
            try { engine.join(code,friend) }
            catch(e:Exception) { failure(e);status("未连接") }
            finally { screen.update { it.copy(joining=false) } }
        }
    }
    fun forget(peer:Peer) { engine.forget(peer.id) }

    fun pick(uris: List<Uri>, text:String?=null) {
        if (screen.value.sending) { error("请等本次发送结束后再添加文件");return }
        preparing?.cancel()
        preparing=scope.launch {
            try {
                val files=if (uris.isNotEmpty()) uris.distinct().map { sharedItem(it) }
                else {
                    val data=text?.toByteArray() ?: return@launch
                    listOf(Item("分享文本.txt",data.size.toLong()){ data.inputStream() })
                }
                ensureActive()
                screen.update { it.copy(items=files,status="点设备或亲友头像发送",error=null) }
            } catch (e:CancellationException) { throw e }
              catch (e:Exception) { failure(e) }
        }
    }
    fun clear() { preparing?.cancel();screen.update { it.copy(items=emptyList(),status=ui("准备就绪","Ready"),progress=null) } }
    fun cancel() { sending?.cancel() }
    fun send(to:Peer) {
        val batch=screen.value.items
        if (screen.value.sending || batch.isEmpty()) return
        screen.update { it.copy(sending=true,error=null,status=ui("正在连接 · ${to.displayName}","Connecting · ${to.displayName}")) }
        val service=Intent(this,TransferService::class.java)
        runCatching { startForegroundService(service) }
        sending=scope.launch {
            try {
                for (item in batch) {
                    engine.send(to,item)
                    screen.update { it.copy(items=it.items.drop(1)) }
                }
                status(ui("已送达 · ${to.displayName}","Delivered · ${to.displayName}"))
            } catch (e:TimeoutCancellationException) { failure(e);status("等待超时") }
              catch (e:CancellationException) { status("已取消，可重新发送续传") }
              catch (e:Exception) { failure(e);status("未完成发送") }
            finally {
                stopService(service)
                screen.update { it.copy(sending=false,progress=null) }
            }
        }
    }
}
