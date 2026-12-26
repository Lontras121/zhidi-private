package com.lontras.zhidi

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue

class MainActivity: ComponentActivity() {
    private val app get() = application as ZhidiApp
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState==null) accept(intent)
        setContent {
            val state by app.screen.collectAsStateWithLifecycle()
            Home(app,state)
        }
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        accept(intent)
    }
    override fun onStart() { super.onStart();app.visible=true }
    override fun onStop() { app.visible=false;super.onStop() }

    @Suppress("DEPRECATION")
    private fun accept(incoming: Intent) {
        if (incoming.action !in listOf(Intent.ACTION_SEND,Intent.ACTION_SEND_MULTIPLE,Intent.ACTION_VIEW)) return
        val files=mutableSetOf<Uri>()
        runCatching {
            when (incoming.action) {
                Intent.ACTION_VIEW -> incoming.data?.let(files::add)
                Intent.ACTION_SEND -> incoming.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(files::add)
                Intent.ACTION_SEND_MULTIPLE -> incoming.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let(files::addAll)
            }
            incoming.clipData?.let { clips ->
                for(i in 0 until clips.itemCount) clips.getItemAt(i).uri?.let(files::add)
            }
            app.pick(files.filter { it.scheme=="content" },incoming.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString())
        }.onFailure { app.status("请从原应用重新分享文件") }
    }
}
