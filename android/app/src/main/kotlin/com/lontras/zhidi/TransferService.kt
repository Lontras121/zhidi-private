package com.lontras.zhidi

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

class TransferService: Service() {
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onCreate() {
        super.onCreate()
        val manager=getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("files","文件发送",NotificationManager.IMPORTANCE_LOW))
        val open=PendingIntent.getActivity(this,0,Intent(this,MainActivity::class.java),PendingIntent.FLAG_IMMUTABLE)
        val notification=Notification.Builder(this,"files").setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("直递正在发送文件").setContentText("轻触查看进度或取消发送")
            .setContentIntent(open).setOngoing(true).build()
        startForeground(1,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }
    override fun onStartCommand(intent: Intent?,flags: Int,startId: Int)=START_NOT_STICKY
    override fun onTimeout(startId: Int, fgsType: Int) {
        (application as ZhidiApp).cancel()
        stopSelf()
    }
}
