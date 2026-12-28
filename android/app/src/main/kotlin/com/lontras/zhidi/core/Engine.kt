package com.lontras.zhidi.core

import computer.iroh.Endpoint
import computer.iroh.EndpointOptions
import computer.iroh.presetN0
import kotlinx.coroutines.*
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

interface Events {
    fun store(profile: Profile)
    fun status(message: String)
    fun progress(name: String, bytes: Long, total: Long, route: String)
    suspend fun approve(contact: Contact, file: String?, size: Long): Boolean
    fun pendingFile(peer: Peer, name: String, size: Long): PendingFile
    fun paired(peer: Peer)
}

data class Invite(val ticket: String, val code: String, val token: String, val friend: Boolean, val expires: Long)

class Engine(private val scope: CoroutineScope, initial: Profile, private val events: Events) {
    @Volatile var profile = initial
        private set
    private lateinit var endpoint: Endpoint
    private val id get() = endpoint.id().toString()
    private val listeners = ConcurrentHashMap<String, Job>()
    private val writing = ConcurrentHashMap.newKeySet<String>()
    private val joining = AtomicBoolean()
    @Volatile private var current: Invite? = null
    private var offer: Job? = null

    suspend fun start() {
        endpoint = Endpoint.bind(EndpointOptions(preset=presetN0(),secretKey=profile.key,alpns=listOf(alpn)))
        scope.launch {
            while (isActive) {
                val incoming = endpoint.acceptNext() ?: break
                launch {
                    try {
                        val conn = withTimeout(18000) { incoming.accept().connect() }
                        try {
                            val remote = conn.remoteId().toString()
                            if (peer(remote)==null && current==null) return@launch
                            handle(Direct(conn,withTimeout(20000) { conn.acceptBi() }),remote)
                        } finally { conn.close(0L,byteArrayOf()) }
                    } catch (e: CancellationException) { throw e }
                      catch (_: Exception) { /* A cancelled or incomplete handshake has no file. */ }
                }
            }
        }
        profile.peers.forEach { listen(it.id,it.key.un64()) }
    }
    suspend fun close() {
        dismiss()
        listeners.values.forEach { it.cancel() }
        if (::endpoint.isInitialized) endpoint.shutdown()
    }
    private fun peer(id: String) = profile.peers.firstOrNull { it.id==id }
    private fun identity(): Peer {
        val addr = endpoint.addr()
        return Peer(id,profile.name,addr.directAddresses().filter(::localAddress).take(8),addr.relayUrl(),"android")
    }
    @Synchronized private fun save(change: (Profile) -> Profile) {
        val next = change(profile)
        events.store(next)
        profile = next
    }
    fun rename(newName: String) {
        val clean = newName.trim().filterNot(Char::isISOControl).take(24)
        require(clean.isNotEmpty())
        save { Profile(it.key, clean, it.account, it.peers) }
    }
    fun createAccount(name: String, recovery: String) = save {
        require(it.account==null)
        Profile(it.key,it.name,Account.create(name,recovery),it.peers)
    }
    fun forget(device: String) {
        save { p -> Profile(p.key,p.name,p.account,p.peers.filterNot { it.id==device }) }
        listeners.remove(device)?.cancel()
    }
    fun dismiss() {
        current=null
        listeners.remove("invite")?.cancel()
        offer?.cancel()
    }
    fun invite(friend: Boolean): Invite {
        dismiss()
        val token = bytes(32).b64()
        val info = identity().publicInfo().put("token",token)
        if (friend) info.put("profile",requireNotNull(profile.account).card("invite",token,id,id))
        val ticket = (if(friend) FRIEND else OWN)+info.toString().toByteArray().b64()
        val result = Invite(ticket,Codes.generate(),token,friend,System.nanoTime()+300_000_000_000L)
        current=result
        listen("invite",token.un64())
        offer = scope.launch { withTimeoutOrNull(300000) { Codes.offer(result.code,ticket) } }
        return result
    }
    private fun listen(address: String, key: ByteArray) {
        listeners.remove(address)?.cancel()
        listeners[address]=scope.launch {
            val seen=LinkedHashSet<String>()
            while (isActive) {
                if (address=="invite" && (current?.expires ?: 0L) <= System.nanoTime()) break
                try {
                    val pipe=Relay.listen(key,id)
                    if (!seen.add(pipe.requestId)) continue
                    if (seen.size>128) seen.remove(seen.first())
                    scope.launch { handle(pipe,if(address=="invite") null else address) }
                } catch (_: TimeoutCancellationException) { continue }
                  catch (e: CancellationException) { throw e }
                  catch (_: Exception) { delay(3500) }
            }
        }
    }
    private suspend fun handle(link: Wire, remote: String?) {
        try {
            val head = withTimeout(18000) { link.message() }
            if (head.optString("op")=="pair") {
                authorize(head,link,remote)
                return
            }
            val from=remote?.let(::peer)
            require(head.optString("op")=="send" && from!=null) { "请先配对" }
            val name=head.getString("name")
            val size=head.getLong("size")
            checkFile(name,size)
            if (from.contact!=null) require(events.approve(from.contact,name,size)) { "对方拒绝接收或等待超时" }
            require(peer(from.id)===from) { "联系人已移除" }
            val key="${from.id}/$name"
            require(writing.add(key)) { "同一文件正在接收" }
            try {
                val saved=events.pendingFile(from,name,size).use {
                    Transfer.receive(link,it,name,size,events::progress)
                }
                events.status("已保存到下载 · $saved")
            } finally { writing.remove(key) }
        } catch (e: CancellationException) { throw e }
          catch (e: Exception) {
            val text=if (e is IllegalArgumentException) e.message?.take(80) else null
            runCatching { link.packet(json("error" to (text ?: "接收未完成"))); link.finish(); link.received() }
            events.status(text ?: "接收中断，重新发送可续传")
        }
    }
    private suspend fun authorize(head: JSONObject, link: Wire, remote: String?) {
        val inv=requireNotNull(current) { "请刷新配对码" }
        require(System.nanoTime()<inv.expires && head.optString("token")==inv.token) { "邀请码已失效" }
        val incoming=Peer.parse(head.getJSONObject("peer"))
        require(remote==null || remote==incoming.id)
        require(inv.friend==head.has("profile") && joining.compareAndSet(false,true)) { "请检查邀请类型" }
        try {
            val reply=json("peer" to identity().publicInfo())
            val account=if(inv.friend) {
                val other=Account.verify(head.getJSONObject("profile"),"join",inv.token,id,incoming.id)
                checkRelation(incoming.id, other)
                require(events.approve(other,null,0)) { "对方拒绝添加或等待超时" }
                reply.put("profile",requireNotNull(profile.account).card("invite",inv.token,id,id))
                other
            } else null
            require(current===inv && System.nanoTime()<inv.expires) { "邀请已关闭" }
            val paired=remember(incoming.copy(contact=account),inv.token,incoming.id,id)
            dismiss()
            link.packet(reply)
            link.finish()
            link.received()
            events.paired(paired)
        } finally { joining.set(false) }
    }

    suspend fun join(input: String, friend: Boolean) {
        val raw=input.trim()
        val ticket=if(raw.startsWith("zhidi:")) raw else Codes.fetch(raw)
        val prefix=if (friend) FRIEND else OWN
        require(ticket.startsWith(prefix) && ticket.length<=4096) { "请检查邀请码类型" }
        val data=JSONObject(String(ticket.removePrefix(prefix).un64(),Charsets.UTF_8))
        val token=data.getString("token")
        require(token.un64().size==32)
        val host=Peer.parse(data).copy(key=token)
        val msg=json("op" to "pair","peer" to identity().publicInfo(),"token" to token)
        val card=if(friend) {
            val owner=requireNotNull(profile.account) { "请先创建账号" }
            msg.put("profile",owner.card("join",token,host.id,id))
            Account.verify(data.getJSONObject("profile"),"invite",token,host.id,host.id)
        } else null
        checkRelation(host.id,card)
        val link=connect(endpoint,host)
        try {
            link.packet(msg)
            link.finish()
            val reply=link.message()
            val remote=Peer.parse(reply.getJSONObject("peer"))
            require(remote.id==host.id)
            if (friend) require(card==Account.verify(reply.getJSONObject("profile"),"invite",token,host.id,host.id))
            val paired=remember(remote.copy(contact=card),token,id,host.id)
            events.paired(paired)
        } finally { link.close() }
    }
    private fun checkRelation(device: String, contact: Contact?) {
        require(device!=id) { "不能与本机配对" }
        if(contact!=null) require(contact.id!=profile.account?.id) { "同账号请通过添加设备连接" }
        val old=peer(device)
        require(old==null || old.contact?.id==contact?.id) { "请先移除旧的配对关系" }
    }
    private fun remember(remote: Peer, token: String, guest: String, host: String): Peer {
        checkRelation(remote.id,remote.contact)
        val key=token.un64().mac("bind/$guest/$host")
        val paired=remote.copy(key=key.b64())
        save { p -> Profile(p.key,p.name,p.account,p.peers.filterNot { it.id==remote.id }+paired) }
        listen(remote.id,key)
        return paired
    }
    suspend fun send(to: Peer, item: Item) {
        require(peer(to.id)==to) { "请重新选择接收设备" }
        val link=connect(endpoint,to)
        try { Transfer.send(link,item,events::progress) } finally { link.close() }
    }
}
