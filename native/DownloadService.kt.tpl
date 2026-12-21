
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/** Service foreground sederhana agar proses tidak dimatikan saat mengunduh di latar belakang. */
class DownloadService : Service() {
    companion object {
        const val NOTIF_ID = 4201
        const val CH = "lanfa_dl"
        const val CH_DONE = "lanfa_dl_done"

        @Volatile
        var running = false

        /** Dipasang MainActivity: meneruskan tombol notifikasi ke Dart. */
        @Volatile
        var onAction: ((String) -> Unit)? = null

        private fun actionIntent(ctx: Context, action: String, code: Int): PendingIntent {
            val i = Intent(ctx, DownloadService::class.java).setAction(action)
            val flags = if (Build.VERSION.SDK_INT >= 23)
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            else PendingIntent.FLAG_UPDATE_CURRENT
            return PendingIntent.getService(ctx, code, i, flags)
        }

        private fun channel(ctx: Context, id: String, name: String, importance: Int) {
            if (Build.VERSION.SDK_INT >= 26) {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (nm.getNotificationChannel(id) == null) {
                    nm.createNotificationChannel(NotificationChannel(id, name, importance))
                }
            }
        }

        private fun openIntent(ctx: Context): PendingIntent? {
            val li = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: return null
            val flags = if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0
            return PendingIntent.getActivity(ctx, 0, li, flags)
        }

        fun build(ctx: Context, text: String, pct: Int): Notification {
            channel(ctx, CH, "Unduhan", NotificationManager.IMPORTANCE_LOW)
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CH) else Notification.Builder(ctx)
            b.setSmallIcon(android.R.drawable.stat_sys_download)
            b.setContentTitle("Lanfa Browser")
            b.setContentText(text)
            b.setOngoing(true)
            if (pct >= 0) b.setProgress(100, pct, false) else b.setProgress(0, 0, true)
            openIntent(ctx)?.let { b.setContentIntent(it) }
            b.addAction(android.R.drawable.ic_media_pause, "Jeda semua", actionIntent(ctx, "pause_all", 11))
            b.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Batal", actionIntent(ctx, "cancel_all", 12))
            return b.build()
        }

        fun buildDone(ctx: Context, title: String, text: String): Notification {
            channel(ctx, CH_DONE, "Unduhan selesai", NotificationManager.IMPORTANCE_DEFAULT)
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CH_DONE) else Notification.Builder(ctx)
            b.setSmallIcon(android.R.drawable.stat_sys_download_done)
            b.setContentTitle(title)
            b.setContentText(text)
            b.setAutoCancel(true)
            openIntent(ctx)?.let { b.setContentIntent(it) }
            return b.build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val act = intent?.action
        if (act == "pause_all" || act == "cancel_all") {
            onAction?.invoke(act)
            if (!running) stopSelf()
            return START_NOT_STICKY
        }
        val text = intent?.getStringExtra("text") ?: "Mengunduh"
        val pct = intent?.getIntExtra("pct", -1) ?: -1
        val n = build(this, text, pct)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, n)
        }
        running = true
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // App di-swipe dari recents: mesin Dart sudah mati, jangan sisakan notifikasi yatim.
        running = false
        stopForeground(true)
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}
