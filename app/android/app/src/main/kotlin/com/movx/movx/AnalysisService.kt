package com.movx.movx

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the app alive while an analysis runs in the background (A8, FR-M7-11): a foreground service with a
 * progress notification. The work itself stays on MainActivity's analysis thread; this only stops Android
 * killing the process when the coach switches away to record the next delivery.
 */
class AnalysisService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = notification(this, intent?.getStringExtra("text") ?: "Analysing a delivery", intent?.getIntExtra("percent", -1) ?: -1)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val ID = 7
        private const val CHANNEL = "analysis"

        private fun notification(c: Context, text: String, percent: Int): Notification {
            val nm = c.getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(NotificationChannel(CHANNEL, "Analysis", NotificationManager.IMPORTANCE_LOW))
            }
            val open = c.packageManager.getLaunchIntentForPackage(c.packageName)
            val pi = android.app.PendingIntent.getActivity(c, 0, open, android.app.PendingIntent.FLAG_IMMUTABLE)
            return Notification.Builder(c, CHANNEL)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("movx")
                .setContentText(text)
                .setContentIntent(pi)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .apply { if (percent >= 0) setProgress(100, percent, false) else setProgress(0, 0, true) }
                .build()
        }

        fun start(c: Context, text: String) {
            runCatching { c.startForegroundService(Intent(c, AnalysisService::class.java).putExtra("text", text)) }
        }

        /** Updates the notification in place (no new service start). */
        fun update(c: Context, text: String, percent: Int) {
            runCatching { c.getSystemService(NotificationManager::class.java).notify(ID, notification(c, text, percent)) }
        }

        fun stop(c: Context) {
            runCatching { c.stopService(Intent(c, AnalysisService::class.java)) }
        }
    }
}
