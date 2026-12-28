package com.lontras.zhidi

import android.app.DownloadManager
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import com.lontras.zhidi.core.Peer
import java.util.Locale

val Blue=Color(0xFF007AFF)
val Indigo=Color(0xFF5856D6)
val Emerald=Color(0xFF25AD60)
val Amber=Color(0xFFF5911D)
val Ink=Color(0xFF1D2026)
val Muted=Color(0xFF636976)
val Ice=Color(0xFFF2F4F8)
private val colors=lightColorScheme(primary=Blue,onPrimary=Color.White,background=Ice,onBackground=Ink,
    surface=Color.White,onSurface=Ink,surfaceContainerHigh=Color.White,secondary=Blue)
fun fileSize(n: Long): String = when {
    n>=1073741824 -> String.format(Locale.ROOT,"%.2f GiB",n/1073741824.0)
    n>=1048576 -> String.format(Locale.ROOT,"%.1f MiB",n/1048576.0)
    n>=1024 -> "${n/1024} KiB"
    else -> "$n B"
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Home(app:ZhidiApp, state:Screen) {
    val context=LocalContext.current
    val clipboard=LocalClipboardManager.current
    val language by app.language.collectAsState()
    val savedRelay by app.customRelay.collectAsState()
    var tab by remember { mutableIntStateOf(0) }
    var panel by remember { mutableStateOf("") }
    var showTextDialog by remember { mutableStateOf(false) }
    var textDraft by remember { mutableStateOf("") }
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
        Scaffold(
            containerColor=Ice,
            bottomBar={
                NavigationBar(containerColor=Color.White) {
                    NavigationBarItem(selected=tab==0,onClick={tab=0},icon={Icon(Icons.AutoMirrored.Filled.Send,null)},label={Text(tr(language,"tab_send"))})
                    NavigationBarItem(selected=tab==1,onClick={tab=1},icon={Icon(Icons.Default.Home,null)},label={Text(tr(language,"tab_receive"))})
                    NavigationBarItem(selected=tab==2,onClick={tab=2},icon={Icon(Icons.Default.Settings,null)},label={Text(tr(language,"tab_settings"))})
                }
            }
        ) { inner ->
            Column(Modifier.padding(inner).fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal=18.dp,vertical=12.dp),
                verticalArrangement=Arrangement.spacedBy(16.dp)) {
                when (tab) {
                    0 -> {
                        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                            Image(painterResource(R.drawable.app_icon),null,Modifier.size(34.dp))
                            Text(tr(language,"app_name"),fontWeight=FontWeight.Bold,fontSize=24.sp,modifier=Modifier.padding(start=10.dp))
                        }
                        // Hero status card
                        Surface(shape=RoundedCornerShape(22.dp), modifier=Modifier.fillMaxWidth().clickable { tab=2 }) {
                            Box(Modifier.background(Brush.horizontalGradient(listOf(Blue, Color(0xFF295CEB)))).padding(18.dp)) {
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Box(Modifier.size(46.dp).background(Color.White.copy(alpha=0.22f),RoundedCornerShape(14.dp)),contentAlignment=Alignment.Center) {
                                        Icon(Icons.Default.Phone,null,tint=Color.White)
                                    }
                                    Column(Modifier.weight(1f).padding(start=14.dp)) {
                                        Text(state.deviceName.ifBlank { tr(language,"app_name") },color=Color.White,fontWeight=FontWeight.Bold,fontSize=17.sp)
                                        Text(if(savedRelay.isBlank()) tr(language,"relay_public") else tr(language,"relay_custom"),
                                            color=Color.White.copy(alpha=0.88f),fontSize=12.sp)
                                    }
                                    Icon(Icons.Default.Settings,null,tint=Color.White.copy(alpha=0.85f))
                                }
                            }
                        }
                        // 2x2 Tactile Quick Action Grid
                        Row(Modifier.fillMaxWidth(), horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                            ActionCard(Modifier.weight(1f),Blue,Icons.Default.Star,tr(language,"select_photos"),tr(language,"photos_sub"),!state.sending) {
                                chosen=null;gallery.launch(PickVisualMediaRequest(PickVisualMedia.ImageAndVideo))
                            }
                            ActionCard(Modifier.weight(1f),Indigo,Icons.Default.List,tr(language,"select_files"),tr(language,"files_sub"),!state.sending) {
                                chosen=null;choose()
                            }
                        }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                            ActionCard(Modifier.weight(1f),Emerald,Icons.Default.Edit,tr(language,"send_text"),tr(language,"text_sub"),!state.sending) {
                                textDraft = clipboard.getText()?.text ?: ""
                                showTextDialog = true
                            }
                            ActionCard(Modifier.weight(1f),Amber,Icons.Default.Add,tr(language,"add_device"),tr(language,"pair_sub"),state.ready && !state.sending) {
                                panel="own"
                            }
                        }
                        // Queue or live transfer progress card
                        if (state.items.isNotEmpty() || state.progress!=null) {
                            Surface(shape=RoundedCornerShape(20.dp),color=Color.White,modifier=Modifier.fillMaxWidth()) {
                                Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                                    Row(verticalAlignment=Alignment.CenterVertically) {
                                        Column(Modifier.weight(1f)) {
                                            Text(state.items.firstOrNull()?.name ?: tr(language,"receiving"),fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
                                            if(state.items.isNotEmpty()) Text(trf(language,"items",state.items.size,fileSize(state.items.sumOf { it.size })),color=Muted,fontSize=13.sp)
                                        }
                                        if (state.sending) TextButton(onClick=app::cancel){ Text(tr(language,"cancel")) }
                                        else if (state.items.isNotEmpty()) TextButton(onClick=app::clear){ Text(tr(language,"clear")) }
                                    }
                                    state.progress?.let { p -> LinearProgressIndicator(progress={p.coerceIn(0f,1f)},modifier=Modifier.fillMaxWidth()) }
                                    Text(state.status,color=Muted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                                }
                            }
                        }
                        // Devices section
                        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                            Text(tr(language,"my_devices"),fontSize=20.sp,fontWeight=FontWeight.Bold)
                            Spacer(Modifier.weight(1f))
                            TextButton(enabled=state.ready,onClick={panel="own"}) { Text(tr(language,"add_device")) }
                        }
                        if (state.peers.isEmpty()) {
                            Surface(shape=RoundedCornerShape(22.dp),color=Color.White,modifier=Modifier.fillMaxWidth()) {
                                Column(Modifier.padding(24.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(10.dp)) {
                                    Equipment(Modifier.fillMaxWidth().height(140.dp))
                                    Text(tr(language,"add_first"),fontSize=19.sp,fontWeight=FontWeight.Bold)
                                    Text(tr(language,"scan_or_code"),color=Muted,fontSize=13.sp,textAlign=TextAlign.Center)
                                    Button(enabled=state.ready,onClick={panel="own"},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"add_device")) }
                                }
                            }
                        } else {
                            state.peers.forEach { p ->
                                Surface(shape=RoundedCornerShape(20.dp),color=Color.White,modifier=Modifier.fillMaxWidth()
                                    .clip(RoundedCornerShape(20.dp))
                                    .combinedClickable(enabled=!state.sending,onLongClick={removing=p},onClick={
                                        if(state.items.isEmpty()) { chosen=p;choose() } else app.send(p)
                                    })) {
                                    Row(Modifier.padding(16.dp),verticalAlignment=Alignment.CenterVertically) {
                                        Equipment(Modifier.size(56.dp),p.platform)
                                        Column(Modifier.weight(1f).padding(start=14.dp)) {
                                            Text(p.displayName,fontWeight=FontWeight.SemiBold,fontSize=16.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                                            Text(if(state.items.isEmpty()) tr(language,"send_file_hint") else tr(language,"tab_send"),color=Blue,fontSize=12.sp)
                                        }
                                        Icon(Icons.AutoMirrored.Filled.Send,null,tint=Blue)
                                    }
                                }
                            }
                        }
                    }
                    1 -> {
                        Text(tr(language,"tab_receive"),fontWeight=FontWeight.Bold,fontSize=24.sp)
                        Surface(shape=RoundedCornerShape(24.dp),color=Color.White,modifier=Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(24.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(14.dp)) {
                                Box(Modifier.size(84.dp).background(Color(0xFFE6F1FF),CircleShape),contentAlignment=Alignment.Center) {
                                    Icon(Icons.Default.CheckCircle,null,tint=Blue,modifier=Modifier.size(40.dp))
                                }
                                Text(state.deviceName.ifBlank { tr(language,"app_name") },fontSize=20.sp,fontWeight=FontWeight.Bold)
                                Text(if(state.progress!=null) state.status else tr(language,"ready_receive"),color=Muted,fontSize=13.sp,textAlign=TextAlign.Center)
                                state.progress?.let { p -> LinearProgressIndicator(progress={p.coerceIn(0f,1f)},modifier=Modifier.fillMaxWidth()) }
                                Button(onClick={
                                    runCatching { context.startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)) }
                                        .onFailure { app.status(if(language=="en")"Open your file manager's Downloads folder" else "请打开文件管理器的下载目录") }
                                },modifier=Modifier.fillMaxWidth()) {
                                    Text(tr(language,"open_downloads"),modifier=Modifier.padding(vertical=4.dp))
                                }
                            }
                        }
                    }
                    2 -> {
                        Text(tr(language,"tab_settings"),fontWeight=FontWeight.Bold,fontSize=24.sp)
                        var nameDraft by remember(state.deviceName) { mutableStateOf(state.deviceName) }
                        var relayDraft by remember(savedRelay) { mutableStateOf(savedRelay) }
                        var langMenu by remember { mutableStateOf(false) }
                        Surface(shape=RoundedCornerShape(22.dp),color=Color.White,modifier=Modifier.fillMaxWidth()) {
                            Column(Modifier.padding(18.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
                                Text(tr(language,"device_name"),fontWeight=FontWeight.SemiBold,fontSize=16.sp)
                                OutlinedTextField(nameDraft,{nameDraft=it.take(24)},singleLine=true,modifier=Modifier.fillMaxWidth())
                                if (nameDraft.trim().isNotEmpty() && nameDraft.trim() != state.deviceName) {
                                    Button(onClick={app.renameDevice(nameDraft)},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"save")) }
                                }
                                HorizontalDivider()
                                Row(verticalAlignment=Alignment.CenterVertically) {
                                    Text(tr(language,"language"),fontWeight=FontWeight.SemiBold,modifier=Modifier.weight(1f))
                                    Box {
                                        TextButton(onClick={langMenu=true}) { Text(if(language=="en")tr(language,"english") else tr(language,"chinese")) }
                                        DropdownMenu(expanded=langMenu,onDismissRequest={langMenu=false}) {
                                            DropdownMenuItem(text={Text("中文")},onClick={app.setLanguage("zh");langMenu=false})
                                            DropdownMenuItem(text={Text("English")},onClick={app.setLanguage("en");langMenu=false})
                                        }
                                    }
                                }
                                HorizontalDivider()
                                Text(tr(language,"custom_relay"),fontWeight=FontWeight.SemiBold,fontSize=16.sp)
                                OutlinedTextField(relayDraft,{relayDraft=it.take(200)},label={Text("https://relay.example.com")},singleLine=true,modifier=Modifier.fillMaxWidth())
                                Text(tr(language,"custom_relay_hint"),color=Muted,fontSize=12.sp)
                                if (relayDraft.trim() != savedRelay) {
                                    Button(onClick={app.updateRelay(relayDraft)},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"save_relay")) }
                                }
                                HorizontalDivider()
                                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                                    Text(tr(language,"app_name"),color=Muted)
                                    Spacer(Modifier.weight(1f))
                                    Text("v1.7.0",color=Muted)
                                }
                            }
                        }
                    }
                }
            }
        }
        if (panel == "own") {
            InviteSheet(app,state,false) { app.dismiss();panel="" }
        }
        if (showTextDialog) {
            AlertDialog(
                onDismissRequest={showTextDialog=false},
                title={Text(tr(language,"send_text"))},
                text={
                    Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(textDraft,{textDraft=it},label={Text(tr(language,"send_text_hint"))},minLines=4,maxLines=8,modifier=Modifier.fillMaxWidth())
                        TextButton(onClick={ textDraft = clipboard.getText()?.text ?: textDraft }) { Text(tr(language,"paste_clipboard")) }
                    }
                },
                confirmButton={
                    Button(enabled=textDraft.isNotBlank(),onClick={
                        app.pick(emptyList(),textDraft)
                        showTextDialog=false
                    }) { Text(tr(language,"add_to_queue")) }
                },
                dismissButton={ TextButton(onClick={showTextDialog=false}) { Text(tr(language,"cancel")) } }
            )
        }
        removing?.let { p ->
            Confirm(if(language=="en")"Remove ${p.displayName}?" else "移除 ${p.displayName}？",if(language=="en")"Local files stay on this device. Pair again to transfer." else "本地文件仍会保留，再次互传需要重新添加。",tr(language,"remove"),tr(language,"cancel"),
                {app.forget(p);removing=null},{removing=null})
        }
        state.error?.let {
            AlertDialog(onDismissRequest=app::clearError,title={Text(if(language=="en")"Notice" else "提示")},text={Text(it)},
                confirmButton={TextButton(onClick=app::clearError) { Text(tr(language,"know")) }})
        }
    }
}

@Composable
private fun ActionCard(modifier:Modifier, tint:Color, icon:ImageVector, title:String, subtitle:String, enabled:Boolean, onClick:()->Unit) {
    Surface(
        shape=RoundedCornerShape(20.dp),
        color=Color.White,
        modifier=modifier.height(114.dp).clip(RoundedCornerShape(20.dp)).clickable(enabled=enabled,onClick=onClick)
    ) {
        Column(Modifier.padding(14.dp),verticalArrangement=Arrangement.SpaceBetween) {
            Box(Modifier.size(42.dp).background(tint,RoundedCornerShape(12.dp)),contentAlignment=Alignment.Center) {
                Icon(icon,null,tint=Color.White)
            }
            Column {
                Text(title,fontWeight=FontWeight.Bold,fontSize=14.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(subtitle,color=Muted,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun Confirm(title:String,text:String,action:String,cancel:String,yes:()->Unit,no:()->Unit) {
    AlertDialog(onDismissRequest=no,title={Text(title)},text={Text(text)},
        confirmButton={Button(onClick=yes){Text(action)}},dismissButton={TextButton(onClick=no){Text(cancel)}})
}
