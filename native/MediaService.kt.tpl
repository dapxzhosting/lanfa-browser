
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

/**
 * Service foreground agar proses tetap hidup saat media diputar di latar belakang.
 * Notifikasi punya tombol Jeda/Lanjut dan Berhenti; aksinya diteruskan ke Dart
 * lewat MainActivity (lihat MediaService.listener).
 */
class MediaService : Service() {
    companion object {
        const val NOTIF_ID = 4202
        const val CH = "lanfa_media"

        @Volatile
        var listener: ((String) -> Unit)? = null

        private fun flags(): Int = if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0

        private fun build(ctx: Context, title: String): Notification {
            if (Build.VERSION.SDK_INT >= 26) {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (nm.getNotificationChannel(CH) == null) {
                    nm.createNotificationChannel(
                        NotificationChannel(CH, "Putar di latar belakang", NotificationManager.IMPORTANCE_LOW)
                    )
                }
            }
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CH) else Notification.Builder(ctx)
            b.setSmallIcon(android.R.drawable.ic_media_play)
            b.setContentTitle("Lanfa Browser")
            b.setContentText(title)
            b.setOngoing(true)

            val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
            if (open != null) b.setContentIntent(PendingIntent.getActivity(ctx, 0, open, flags()))

            val toggle = Intent(ctx, MediaService::class.java).setAction("toggle")
            val stop = Intent(ctx, MediaService::class.java).setAction("stop")
            b.addAction(
                android.R.drawable.ic_media_pause,
                "Jeda / Lanjut",
                PendingIntent.getService(ctx, 1, toggle, flags())
            )
            b.addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Berhenti",
                PendingIntent.getService(ctx, 2, stop, flags())
            )
            return b.build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            "toggle" -> {
                listener?.invoke("toggle")
                return START_NOT_STICKY
            }
            "stop" -> {
                listener?.invoke("stop")
                stopSelf()
                return START_NOT_STICKY
            }
        }
        val title = intent?.getStringExtra("title") ?: "Memutar media"
        val n = build(this, title)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIF_ID, n)
        }
        return START_NOT_STICKY
    }
}
