package app.fiveam

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

class DeepWorkLockService : Service() {
    private val onWake = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            DeepWorkLock.checkEnd()
            if (intent.action == Intent.ACTION_USER_PRESENT) DeepWorkLock.coverAfterUnlock()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        registerReceiver(
            onWake,
            IntentFilter(Intent.ACTION_USER_PRESENT).apply { addAction(Intent.ACTION_SCREEN_ON) }
        )
    }

    override fun onDestroy() {
        unregisterReceiver(onWake)
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (DeepWorkLock.restore(this)) DeepWorkLock.coverIfAppIsAway()
        if (!DeepWorkLock.active) {
            stopSelf()
            return START_NOT_STICKY
        }
        stayAlive()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        DeepWorkLock.appOnScreen = false
        DeepWorkLock.cover()
    }

    private fun stayAlive() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                )
            } else {
                startForeground(NOTIFICATION_ID, notification())
            }
        } catch (e: Exception) {
            Log.w("Fiveam", "lock service is not protected: ${e.javaClass.simpleName}")
        }
    }

    private fun notification(): Notification {
        val title = DeepWorkLock.wording("badge", "Глибокий фокус")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, title, NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return builder
            .setSmallIcon(R.drawable.ic_deep_work_lock)
            .setContentTitle(title)
            .setContentText(DeepWorkLock.wording("subtitle", "Телефон заблоковано до кінця сесії."))
            .setContentIntent(PendingIntent.getActivity(this, 30, open, PendingIntent.FLAG_IMMUTABLE))
            .setWhen(DeepWorkLock.endsAtMs)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setOngoing(true)
            .build()
    }

    private companion object {
        const val NOTIFICATION_ID = 7301
        const val CHANNEL_ID = "deep_work_lock"
    }
}
