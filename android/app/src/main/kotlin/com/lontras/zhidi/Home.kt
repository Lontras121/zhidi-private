package com.lontras.zhidi

import android.content.Intent
import android.app.DownloadManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import com.lontras.zhidi.core.Peer
import java.util.Locale

val Blue=Color(0xFF0674E8)
val Ink=Color(0xFF1D2026)
val Muted=Color(0xFF636976)
val Ice=Color(0xFFF5F7FB)
private val colors=lightColorScheme(primary=Blue,onPrimary=Color.White,background=Ice,onBackground=Ink,
    surface=Color.White,onSurface=Ink,surfaceContainerHigh=Color.White,secondary=Blue)
fun fileSize(n: Long): String = when {
    n>=1073741824 -> String.format(Locale.ROOT,"%.2f GiB",n/1073741824.0)
    n>=1048576 -> String.format(Locale.ROOT,"%.1f MiB",n/1048576.0)
    n>=1024 -> "${n/1024} KiB"
    else -> "$n B"
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
fun Home(app:ZhidiApp, state:Screen) {
    val context=LocalContext.current
    val language by app.language.collectAsState()
    var panel by remember { mutableStateOf("") }
    var removing by remember { mutableStateOf<Peer?>(null) }
    var chosen by remember { mutableStateOf<Peer?>(null) }
    val files=rememberLauncherForActivityResult(OpenMultipleDocuments()) { list ->
        if(list.isEmpty()) chosen=null else app.pick(list)
    }
    val gallery=rememberLauncherForActivityResult(PickMultipleVisualMedia(80)) { if(it.isNotEmpty()) app.pick(it) }
    fun choose() = files.launch(arrayOf("*/*"))
    LaunchedEffect(state.items,state.error) {
        if (state.error!=null) chosen=null
        chosen?.let { if(state.items.isNotEmpty() && state.error==null) { chosen=null;app.send(it) } }
    }
    LaunchedEffect(state.paired) {
        if (state.paired>0) { panel="";app.dismiss() }
    }
    MaterialTheme(colorScheme=colors) {
        Surface(color=Ice, modifier=Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().imePadding().padding(horizontal=20.dp)) {
                Row(Modifier.fillMaxWidth().height(68.dp),verticalAlignment=Alignment.CenterVertically) {
                    Image(painterResource(R.drawable.app_icon),null,Modifier.size(33.dp))
                    Text(tr(language,"app_name"),fontWeight=FontWeight.SemiBold,fontSize=21.sp,modifier=Modifier.padding(start=9.dp))
                    Spacer(Modifier.weight(1f))
                    TextButton(enabled=state.ready,onClick={panel="profile"}) {
                        Text(state.owner?.name ?: tr(language,"my_account"),maxLines=1,overflow=TextOverflow.Ellipsis,modifier=Modifier.widthIn(max=104.dp))
                    }
                }
                if (state.items.isNotEmpty() || state.progress!=null) {
                    Surface(shape=RoundedCornerShape(20.dp),color=Color.White) {
                        Column(Modifier.fillMaxWidth().padding(16.dp)) {
                            Row(verticalAlignment=Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(state.items.firstOrNull()?.name ?: tr(language,"receiving"),fontWeight=FontWeight.Medium,
                                        maxLines=1,overflow=TextOverflow.Ellipsis)
                                    if(state.items.isNotEmpty()) Text(trf(language,"items",state.items.size,fileSize(state.items.sumOf { it.size })),color=Muted,fontSize=13.sp)
                                }
                                if (state.sending) TextButton(onClick=app::cancel){ Text(tr(language,"cancel")) }
                                else if (state.items.isNotEmpty()) TextButton(onClick=app::clear){ Text(tr(language,"clear")) }
                            }
                            state.progress?.let { progress ->
                                LinearProgressIndicator(progress={progress.coerceIn(0f,1f)},modifier=Modifier.fillMaxWidth().padding(top=9.dp))
                            }
                        }
                    }
                }
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).fillMaxWidth(),
                    horizontalAlignment=Alignment.CenterHorizontally) {
                    if(state.peers.isEmpty()) {
                        Spacer(Modifier.height(34.dp))
                        Equipment(Modifier.fillMaxWidth().height(192.dp))
                        Text(tr(language,"add_first"),fontSize=23.sp,fontWeight=FontWeight.Bold)
                        Text(tr(language,"scan_or_code"),color=Muted,fontSize=14.sp,modifier=Modifier.padding(top=8.dp,bottom=18.dp))
                        Button(enabled=state.ready,onClick={panel="own"}) { Text(tr(language,"add_device"),modifier=Modifier.padding(horizontal=12.dp,vertical=3.dp)) }
                        TextButton(enabled=state.ready,onClick={panel=if(state.owner==null)"profile" else "friend"}) { Text(tr(language,"invite_family")) }
                    } else {
                        listOf(false,true).forEach { friends ->
                            Row(Modifier.fillMaxWidth().padding(top=14.dp),verticalAlignment=Alignment.CenterVertically) {
                                Text(if(friends)tr(language,"friends") else tr(language,"my_devices"),fontSize=20.sp,fontWeight=FontWeight.SemiBold)
                                Spacer(Modifier.weight(1f))
                                TextButton(enabled=state.ready,onClick={panel=if(!friends)"own" else if(state.owner==null)"profile" else "friend"}) {
                                    Text(if(friends)tr(language,"invite_family") else tr(language,"add_device"))
                                }
                            }
                            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement=Arrangement.SpaceEvenly) {
                                state.peers.filter { (it.contact!=null)==friends }.forEach { p ->
                                    Column(Modifier.width(132.dp).clip(RoundedCornerShape(20.dp))
                                        .combinedClickable(enabled=!state.sending,onLongClick={removing=p},onClick={
                                            if(state.items.isEmpty()) { chosen=p;choose() } else app.send(p)
                                        }).padding(vertical=12.dp),horizontalAlignment=Alignment.CenterHorizontally) {
                                        if (friends) Box(Modifier.size(66.dp).background(Color(0xFFE1EFFF),CircleShape),contentAlignment=Alignment.Center) {
                                            Text(p.displayName.take(1),fontSize=24.sp,color=Blue,fontWeight=FontWeight.Medium)
                                        } else Equipment(Modifier.width(110.dp).height(78.dp),p.platform)
                                        Text(p.displayName,fontWeight=FontWeight.Medium,fontSize=15.sp,maxLines=1,
                                            overflow=TextOverflow.Ellipsis,modifier=Modifier.padding(top=8.dp))
                                        p.contact?.let { Text("ID "+it.id.take(10),color=Muted,fontSize=11.sp) }
                                    }
                                }
                            }
                        }
                    }
                }
                Text(state.status,textAlign=TextAlign.Center,fontSize=13.sp,color=Muted,maxLines=2,overflow=TextOverflow.Ellipsis,
                    modifier=Modifier.fillMaxWidth().padding(vertical=9.dp))
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                    Button(onClick={ chosen=null;choose() },enabled=!state.sending,modifier=Modifier.weight(1f)) { Text(tr(language,"select_files")) }
                    OutlinedButton(enabled=!state.sending,onClick={
                        chosen=null;gallery.launch(PickVisualMediaRequest(PickVisualMedia.ImageAndVideo))
                    },modifier=Modifier.weight(1f)) { Text(tr(language,"select_photos")) }
                }
                TextButton(modifier=Modifier.align(Alignment.CenterHorizontally),onClick={
                    runCatching { context.startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)) }
                        .onFailure { app.status(if(language=="en")"Open your file manager's Downloads folder" else "请打开文件管理器的下载目录") }
                }) { Text(tr(language,"downloads"),color=Muted,fontSize=12.sp) }
            }
        }
        when(panel) {
            "profile" -> AccountSheet(app,state.owner,{panel=""},{panel="friend"})
            "own","friend" -> InviteSheet(app,state,panel=="friend") { app.dismiss();panel="" }
        }
        removing?.let { p ->
            Confirm(if(language=="en")"Remove ${p.displayName}?" else "移除 ${p.displayName}？",if(language=="en")"Local files stay on this device. Pair again to transfer." else "本地文件仍会保留，再次互传需要重新添加。",tr(language,"remove"),tr(language,"cancel"),
                {app.forget(p);removing=null},{removing=null})
        }
        state.prompt?.let {
            val caption=if(it.name==null) if(language=="en")"wants to be your friend" else "请求成为亲友" else if(language=="en")"sent a file" else "发来文件"
            val detail="ID "+it.contact.id.take(12)+(if(it.name!=null)"\n\n${it.name}\n${fileSize(it.size)}" else if(language=="en")"\n\nYou will approve each incoming transfer." else "\n\n添加后，每次接收仍需确认。")
            Confirm(it.contact.name+" "+caption,detail,if(it.name==null)tr(language,"accept") else tr(language,"received"),tr(language,"cancel"),
                {app.answer(true)},{app.answer(false)})
        }
        state.error?.let {
            AlertDialog(onDismissRequest=app::clearError,title={Text(if(language=="en")"Notice" else "提示")},text={Text(it)},
                confirmButton={TextButton(onClick=app::clearError) { Text(tr(language,"know")) }})
        }
    }
}

@Composable
private fun Confirm(title:String,text:String,action:String,cancel:String,yes:()->Unit,no:()->Unit) {
    AlertDialog(onDismissRequest=no,title={Text(title)},text={Text(text)},
        confirmButton={Button(onClick=yes){Text(action)}},dismissButton={TextButton(onClick=no){Text(cancel)}})
}
