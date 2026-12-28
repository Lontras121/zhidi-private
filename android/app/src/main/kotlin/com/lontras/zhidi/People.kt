package com.lontras.zhidi

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import com.google.zxing.BarcodeFormat
import com.journeyapps.barcodescanner.BarcodeEncoder
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.lontras.zhidi.core.Contact
import kotlinx.coroutines.delay

@Composable
private fun Sheet(title: String, close: ()->Unit, secure: Boolean=false, closeText: String="关闭", content: @Composable ColumnScope.()->Unit) {
    val secureFlag=if(secure) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit
    Dialog(onDismissRequest=close,properties=DialogProperties(securePolicy=secureFlag)) {
        Surface(shape=RoundedCornerShape(25.dp)) {
            Column(Modifier.fillMaxWidth().padding(19.dp).verticalScroll(rememberScrollState()),
                verticalArrangement=Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Text(title,fontWeight=FontWeight.Bold,fontSize=21.sp,modifier=Modifier.weight(1f))
                    TextButton(onClick=close) { Text(closeText) }
                }
                content()
            }
        }
    }
}

@Composable
fun SettingsSheet(app:ZhidiApp, currentName:String, close:()->Unit) {
    val language by app.language.collectAsState()
    val savedRelay by app.customRelay.collectAsState()
    var deviceName by remember(currentName) { mutableStateOf(currentName) }
    var relayInput by remember(savedRelay) { mutableStateOf(savedRelay) }
    var languageMenu by remember { mutableStateOf(false) }
    Sheet(tr(language,"settings"),close,false,tr(language,"close")) {
        Text(tr(language,"device_name"),fontWeight=FontWeight.Medium)
        OutlinedTextField(deviceName,{deviceName=it.take(24)},singleLine=true,modifier=Modifier.fillMaxWidth())
        if (deviceName.trim().isNotEmpty() && deviceName.trim() != currentName) {
            Button(onClick={app.renameDevice(deviceName)},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"save")) }
        }
        HorizontalDivider(Modifier.padding(vertical=4.dp))
        Row(verticalAlignment=Alignment.CenterVertically) {
            Text(tr(language,"language"),fontWeight=FontWeight.Medium,modifier=Modifier.weight(1f))
            Box {
                TextButton(onClick={languageMenu=true}) { Text(if(language=="en")tr(language,"english") else tr(language,"chinese")) }
                DropdownMenu(expanded=languageMenu,onDismissRequest={languageMenu=false}) {
                    DropdownMenuItem(text={Text("中文")},onClick={app.setLanguage("zh");languageMenu=false})
                    DropdownMenuItem(text={Text("English")},onClick={app.setLanguage("en");languageMenu=false})
                }
            }
        }
        HorizontalDivider(Modifier.padding(vertical=4.dp))
        Text(tr(language,"custom_relay"),fontWeight=FontWeight.Medium)
        OutlinedTextField(relayInput,{relayInput=it.take(200)},label={Text("https://relay.example.com")},singleLine=true,modifier=Modifier.fillMaxWidth())
        Text(tr(language,"custom_relay_hint"),color=Muted,fontSize=12.sp)
        if (relayInput.trim() != savedRelay) {
            Button(onClick={app.updateRelay(relayInput)},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"save_relay")) }
        }
    }
}

@Composable
fun AccountSheet(app:ZhidiApp, account:Contact?, close:()->Unit, invite:()->Unit) {
    val language by app.language.collectAsState()
    val savedRelay by app.customRelay.collectAsState()
    var relayInput by remember(savedRelay) { mutableStateOf(savedRelay) }
    var name by remember { mutableStateOf("") }
    var recovery by remember { mutableStateOf("") }
    var restore by remember { mutableStateOf(false) }
    var show by remember { mutableStateOf(false) }
    var languageMenu by remember { mutableStateOf(false) }
    Sheet(tr(language,"my_account"),close,true,tr(language,"close")) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            Text(tr(language,"language"),fontWeight=FontWeight.Medium,modifier=Modifier.weight(1f))
            Box {
                TextButton(onClick={languageMenu=true}) { Text(if(language=="en")tr(language,"english") else tr(language,"chinese")) }
                DropdownMenu(expanded=languageMenu,onDismissRequest={languageMenu=false}) {
                    DropdownMenuItem(text={Text("中文")},onClick={app.setLanguage("zh");languageMenu=false})
                    DropdownMenuItem(text={Text("English")},onClick={app.setLanguage("en");languageMenu=false})
                }
            }
        }
        if (account==null) {
            Text(tr(language,"account_intro"),color=Muted,fontSize=14.sp)
            OutlinedTextField(name,{name=it.take(24)},label={Text(tr(language,"nickname"))},singleLine=true,modifier=Modifier.fillMaxWidth())
            if (restore) OutlinedTextField(recovery,{recovery=it.trim()},label={Text(tr(language,"recovery_code"))},
                visualTransformation=PasswordVisualTransformation(),modifier=Modifier.fillMaxWidth(),singleLine=true)
            Button(onClick={app.addAccount(name.trim(),if(restore) recovery else "")},
                enabled=name.isNotBlank() && (!restore || recovery.isNotBlank()),modifier=Modifier.fillMaxWidth()) {
                Text(if(restore)tr(language,"restore_account") else tr(language,"create_account"))
            }
            TextButton(onClick={restore=!restore}) { Text(if(restore)tr(language,"new_account") else tr(language,"login_recovery")) }
        } else {
            Text(account.name,fontSize=20.sp,fontWeight=FontWeight.Medium)
            Text(tr(language,"account_id")+account.id.take(12),color=Muted)
            Button(onClick=invite,modifier=Modifier.fillMaxWidth()){ Text(tr(language,"invite_or_add")) }
            Text(tr(language,"recovery_note"),color=Muted,fontSize=13.sp)
            TextButton(onClick={show=!show}){ Text(if(show)tr(language,"hide_recovery") else tr(language,"show_recovery")) }
            if(show) {
                Text(tr(language,"keep_private"),color=MaterialTheme.colorScheme.error,fontSize=13.sp)
                SelectionContainer { Text(app.recovery(),fontFamily=FontFamily.Monospace,fontSize=13.sp) }
            }
        }
        HorizontalDivider(Modifier.padding(vertical=4.dp))
        Text(tr(language,"custom_relay"),fontWeight=FontWeight.Medium)
        OutlinedTextField(relayInput,{relayInput=it.take(200)},label={Text("https://relay.example.com")},singleLine=true,modifier=Modifier.fillMaxWidth())
        Text(tr(language,"custom_relay_hint"),color=Muted,fontSize=12.sp)
        if (relayInput.trim() != savedRelay) {
            Button(onClick={app.updateRelay(relayInput)},modifier=Modifier.fillMaxWidth()) { Text(tr(language,"save_relay")) }
        }
    }
}

@Composable
fun InviteSheet(app:ZhidiApp,state:Screen,friend:Boolean,close:()->Unit) {
    val language by app.language.collectAsState()
    var code by remember { mutableStateOf("") }
    var display by remember { mutableStateOf(false) }
    var remaining by remember { mutableLongStateOf(300) }
    val scanner=rememberLauncherForActivityResult(ScanContract()){ scan->
        scan.contents?.let { text ->code=text;app.join(text,friend) }
    }
    val invite=state.invitation
    LaunchedEffect(invite?.expires) {
        if(invite!=null) {
            while(true) {
                remaining=((invite.expires-System.nanoTime())/1_000_000_000).coerceAtLeast(0)
                if (remaining==0L) { app.dismiss();display=false;break }
                delay(1000)
            }
        }
    }
    Sheet(if(friend)tr(language,"add_friend") else tr(language,"pair_device"),close,closeText=tr(language,"close")) {
        if (display && invite!=null) {
            val qr=remember(invite.ticket) { BarcodeEncoder().encodeBitmap(invite.ticket,BarcodeFormat.QR_CODE,810,810).asImageBitmap() }
            Image(qr,tr(language,"one_time_qr"),Modifier.fillMaxWidth().height(212.dp))
            SelectionContainer(Modifier.align(Alignment.CenterHorizontally)) {
                Text(invite.code,fontFamily=FontFamily.Monospace,fontSize=23.sp,color=Blue,fontWeight=FontWeight.Bold)
            }
            Text((if(language=="en")"${remaining/60}m ${remaining%60}s left, one use only. " else "剩余 ${remaining/60} 分 ${remaining%60} 秒，仅限一次。")+if(friend)(if(language=="en")"Check the account after they enter it." else "对方输入后，请核对账号。") else (if(language=="en")"Use this for your own device only." else "只给自己的设备使用。"),
                color=Muted,fontSize=13.sp)
            TextButton(onClick={display=false;app.dismiss()}){ Text(tr(language,"scan_other")) }
        } else {
            Text(if(friend)tr(language,"friend_hint") else tr(language,"device_hint"),
                color=Muted,fontSize=14.sp)
            Button(onClick={scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                .setBeepEnabled(false).setOrientationLocked(false).setPrompt(tr(language,"scan_prompt")))},
                enabled=!state.joining,modifier=Modifier.fillMaxWidth()) { Text(tr(language,"scan_qr")) }
            OutlinedTextField(code,{code=it.take(4096)},label={Text(if(friend)tr(language,"friend_code") else tr(language,"device_code"))},
                singleLine=true,modifier=Modifier.fillMaxWidth())
            Button(onClick={app.join(code,friend)},enabled=code.isNotBlank() && !state.joining,modifier=Modifier.fillMaxWidth()){
                Text(if (state.joining)tr(language,"waiting") else tr(language,"connect"))
            }
            TextButton(enabled=!state.joining,onClick={app.invite(friend);display=true},modifier=Modifier.align(Alignment.CenterHorizontally)) {
                Text(if(friend)tr(language,"generate_friend") else tr(language,"show_pair_code"))
            }
        }
    }
}
