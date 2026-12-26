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
private fun Sheet(title: String, close: ()->Unit, secure: Boolean=false, content: @Composable ColumnScope.()->Unit) {
    val secureFlag=if(secure) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit
    Dialog(onDismissRequest=close,properties=DialogProperties(securePolicy=secureFlag)) {
        Surface(shape=RoundedCornerShape(25.dp)) {
            Column(Modifier.fillMaxWidth().padding(19.dp).verticalScroll(rememberScrollState()),
                verticalArrangement=Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Text(title,fontWeight=FontWeight.Bold,fontSize=21.sp,modifier=Modifier.weight(1f))
                    TextButton(onClick=close) { Text("关闭") }
                }
                content()
            }
        }
    }
}

@Composable
fun AccountSheet(app:ZhidiApp, account:Contact?, close:()->Unit, invite:()->Unit) {
    var name by remember { mutableStateOf("") }
    var recovery by remember { mutableStateOf("") }
    var restore by remember { mutableStateOf(false) }
    var show by remember { mutableStateOf(false) }
    Sheet("我的账号",close,true) {
        if (account==null) {
            Text("账号用于和亲友互传。自己的设备可以直接配对。",color=Muted,fontSize=14.sp)
            OutlinedTextField(name,{name=it.take(24)},label={Text("昵称")},singleLine=true,modifier=Modifier.fillMaxWidth())
            if (restore) OutlinedTextField(recovery,{recovery=it.trim()},label={Text("本人恢复码")},
                visualTransformation=PasswordVisualTransformation(),modifier=Modifier.fillMaxWidth(),singleLine=true)
            Button(onClick={app.addAccount(name.trim(),if(restore) recovery else "")},
                enabled=name.isNotBlank() && (!restore || recovery.isNotBlank()),modifier=Modifier.fillMaxWidth()) {
                Text(if(restore)"恢复账号" else "创建账号")
            }
            TextButton(onClick={restore=!restore}) { Text(if(restore)"使用新账号" else "用本人恢复码登录") }
        } else {
            Text(account.name,fontSize=20.sp,fontWeight=FontWeight.Medium)
            Text("账号 ID  "+account.id.take(12),color=Muted)
            Button(onClick=invite,modifier=Modifier.fillMaxWidth()){ Text("邀请或添加亲友") }
            Text("恢复码能在其他设备恢复账号身份。联系人按设备保存，不随账号同步。只给亲友发送一次性邀请码。",color=Muted,fontSize=13.sp)
            TextButton(onClick={show=!show}){ Text(if(show)"隐藏恢复码" else "查看本人恢复码") }
            if(show) {
                Text("请私下保存，切勿转发给任何人。",color=MaterialTheme.colorScheme.error,fontSize=13.sp)
                SelectionContainer { Text(app.recovery(),fontFamily=FontFamily.Monospace,fontSize=13.sp) }
            }
        }
    }
}

@Composable
fun InviteSheet(app:ZhidiApp,state:Screen,friend:Boolean,close:()->Unit) {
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
    Sheet(if(friend)"添加亲友" else "添加设备",close) {
        if (display && invite!=null) {
            val qr=remember(invite.ticket) { BarcodeEncoder().encodeBitmap(invite.ticket,BarcodeFormat.QR_CODE,810,810).asImageBitmap() }
            Image(qr,"一次性二维码",Modifier.fillMaxWidth().height(212.dp))
            SelectionContainer(Modifier.align(Alignment.CenterHorizontally)) {
                Text(invite.code,fontFamily=FontFamily.Monospace,fontSize=23.sp,color=Blue,fontWeight=FontWeight.Bold)
            }
            Text("剩余 ${remaining/60} 分 ${remaining%60} 秒，仅限一次。"+if(friend)"对方输入后，请核对账号。" else "只给自己的设备使用。",
                color=Muted,fontSize=13.sp)
            TextButton(onClick={display=false;app.dismiss()}){ Text("改为扫对方的码") }
        } else {
            Text(if(friend)"双方使用各自账号。每次收件都需要确认。" else "仅连接自己的设备。添加后，文件会自动接收。",
                color=Muted,fontSize=14.sp)
            Button(onClick={scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                .setBeepEnabled(false).setOrientationLocked(false).setPrompt("扫描直递二维码"))},
                enabled=!state.joining,modifier=Modifier.fillMaxWidth()) { Text("扫描二维码") }
            OutlinedTextField(code,{code=it.take(4096)},label={Text(if(friend)"亲友邀请码" else "设备短码")},
                singleLine=true,modifier=Modifier.fillMaxWidth())
            Button(onClick={app.join(code,friend)},enabled=code.isNotBlank() && !state.joining,modifier=Modifier.fillMaxWidth()){
                Text(if (state.joining)"等待对方确认…" else "连接")
            }
            TextButton(enabled=!state.joining,onClick={app.invite(friend);display=true},modifier=Modifier.align(Alignment.CenterHorizontally)) {
                Text(if(friend)"生成亲友邀请" else "显示本机配对码")
            }
        }
    }
}
