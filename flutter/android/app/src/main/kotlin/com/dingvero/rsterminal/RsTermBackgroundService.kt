package com.dingvero.rsterminal

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import java.util.concurrent.atomic.AtomicInteger

class RsTermBackgroundService : Service() {
    companion object {
        const val ACTION_SYNC = "com.dingvero.rsterminal.action.SYNC_BACKGROUND"
        const val ACTION_STOP = "com.dingvero.rsterminal.action.STOP_BACKGROUND"
        const val ACTION_EXIT = "com.dingvero.rsterminal.action.EXIT_APP"
        const val EXTRA_SESSION_COUNT = "sessionCount"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_EXIT_LABEL = "exitLabel"

        private const val CHANNEL_BACKGROUND = "rsterm_background"
        private const val CHANNEL_COMMANDS = "rsterm_commands"
        private const val NOTIFICATION_ID = 1001
        private val commandId = AtomicInteger(2000)

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val background = NotificationChannel(
                CHANNEL_BACKGROUND,
                "Background sessions",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Keeps terminal sessions connected in the background"
                setShowBadge(false)
            }
            val commands = NotificationChannel(
                CHANNEL_COMMANDS,
                "Command notifications",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Notifies when a command finishes while the app is in the background"
            }
            nm.createNotificationChannel(background)
            nm.createNotificationChannel(commands)
        }

        fun showCommandNotification(context: Context, title: String, body: String) {
            ensureChannels(context)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return
            }
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val contentIntent = PendingIntent.getActivity(
                context,
                1,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_COMMANDS)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val notification = builder
                .setSmallIcon(R.drawable.ic_stat_terminal)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(contentIntent)
                .setCategory(Notification.CATEGORY_EVENT)
                .build()
            try {
                nm.notify(commandId.incrementAndGet(), notification)
            } catch (_: SecurityException) {
                // Notification permission was revoked between check and notify.
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels(this)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_EXIT -> {
                requestDartExit()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                stopForegroundCompat()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_SYNC -> {
                val count = intent.getIntExtra(EXTRA_SESSION_COUNT, 0)
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "RsTerminal"
                val body = intent.getStringExtra(EXTRA_BODY) ?: ""
                val exitLabel = intent.getStringExtra(EXTRA_EXIT_LABEL) ?: "Exit"
                if (count <= 0) {
                    stopForegroundCompat()
                    stopSelf()
                    return START_NOT_STICKY
                }
                val notification = buildNotification(title, body, exitLabel)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                acquireWakeLock()
                return START_STICKY
            }
            else -> return START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        stopForegroundCompat()
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopForegroundCompat()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    private fun buildNotification(title: String, body: String, exitLabel: String): Notification {
        val contentIntent = PendingIntent.getActivity(
            this,
            10,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val exitIntent = Intent(this, RsTermBackgroundService::class.java).apply {
            action = ACTION_EXIT
        }
        val exitPending = PendingIntent.getService(
            this,
            11,
            exitIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_BACKGROUND)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_terminal)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, exitLabel, exitPending)
            .build()
    }

    @Suppress("DEPRECATION")
    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            stopForeground(true)
        }
        releaseWakeLock()
    }

    private fun acquireWakeLock() {
        val lock = wakeLock ?: (getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rsterm:background")
            .apply { setReferenceCounted(false) }).also { wakeLock = it }
        if (!lock.isHeld) lock.acquire()
    }

    private fun releaseWakeLock() {
        val lock = wakeLock
        if (lock != null && lock.isHeld) lock.release()
    }

    private fun requestDartExit() {
        val ch = MainActivity.channel
        if (ch == null) {
            exitFallback()
            return
        }
        Handler(Looper.getMainLooper()).post {
            try {
                ch.invokeMethod(
                    "onNotificationExit",
                    null,
                    object : io.flutter.plugin.common.MethodChannel.Result {
                        override fun success(result: Any?) {}
                        override fun error(code: String, message: String?, details: Any?) {
                            exitFallback()
                        }
                        override fun notImplemented() {
                            exitFallback()
                        }
                    },
                )
            } catch (_: Exception) {
                exitFallback()
            }
        }
    }

    private fun exitFallback() {
        stopForegroundCompat()
        stopSelf()
        Handler(Looper.getMainLooper()).postDelayed({
            android.os.Process.killProcess(android.os.Process.myPid())
            Runtime.getRuntime().exit(0)
        }, 150)
    }
}
