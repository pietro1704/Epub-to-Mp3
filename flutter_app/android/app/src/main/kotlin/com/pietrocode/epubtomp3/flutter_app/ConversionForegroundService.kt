package com.pietrocode.epubtomp3.flutter_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Foreground service that keeps the process (and so the Rust conversion) alive while the app is in the
 * background, with an ongoing notification showing percent and ETA. It never cancels the conversion:
 * stopping it only ends the notification.
 */
class ConversionForegroundService : Service() {
    // Reading logs and posting the notification never run on the UI thread.
    private val worker = android.os.HandlerThread("conversion-notification").apply { start() }
    private val handler = Handler(worker.looper)
    private val tick = object : Runnable {
        override fun run() {
            update()
            handler.postDelayed(this, 2000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannel()
        val notification = build(null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        if (startGate.entered()) {
            // The job ended before Android delivered this start; leave only now that it is safe.
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_CANCEL_STALLED) {
            // The user's explicit tap on Cancel; the only way a stall ends the job.
            stalledLiveness.keys.toList().forEach { cancelStalled?.invoke(it) }
        }
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_NOT_STICKY
    }

    /** Android 15 budget for data-sync services: end the service, keep the conversion. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        keepAliveTimedOut?.invoke()
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacks(tick)
        worker.quitSafely()
        super.onDestroy()
    }

    private fun update() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(NOTIFICATION_ID, build(latestProgress()))
    }

    private fun latestProgress(): ConversionProgress? = outputRoots.toList().mapNotNull { root ->
        val dir = File(root)
        val logs = listOf(File(dir, "conversion.log")) +
            (dir.listFiles { f -> f.isDirectory }?.map { File(it, "conversion.log") } ?: emptyList())
        logs.filter { it.isFile }.maxByOrNull { it.lastModified() }?.let { runCatching { ConversionProgressLog.latestInFile(it) }.getOrNull() }
    }.firstOrNull()

    private fun build(progress: ConversionProgress?): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stalled = stalledLiveness.values.firstOrNull()
        val text = when {
            // Rust reports a stall; the job keeps running and only the user may cancel it.
            stalled != null -> getString(R.string.conversion_notification_stalled, ConversionLivenessJson.idleMinutes(stalled))
            progress == null -> getString(R.string.conversion_notification_preparing)
            progress.etaSeconds != null -> getString(
                R.string.conversion_notification_percent_eta, progress.percent,
                ConversionProgressLog.remainingMinutes(progress.etaSeconds)
            )
            else -> getString(R.string.conversion_notification_percent, progress.percent)
        }
        val canCancel = stalled != null && ConversionLivenessJson.offers(stalled, "cancel")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(this)
        return builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(getString(R.string.conversion_notification_title))
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setProgress(100, progress?.percent ?: 0, progress == null)
            .apply {
                if (canCancel) {
                    val cancel = PendingIntent.getService(
                        this@ConversionForegroundService, 1,
                        Intent(this@ConversionForegroundService, ConversionForegroundService::class.java).setAction(ACTION_CANCEL_STALLED),
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                    )
                    addAction(Notification.Action.Builder(null, getString(R.string.conversion_notification_cancel), cancel).build())
                }
            }
            .build()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, getString(R.string.conversion_notification_channel), NotificationManager.IMPORTANCE_LOW)
        )
    }

    companion object {
        private const val CHANNEL_ID = "conversion_progress"
        private const val NOTIFICATION_ID = 4107

        /** Job output directories whose `conversion.log` feeds the notification. */
        @Volatile var outputRoots: Set<String> = emptySet()
        const val ACTION_CANCEL_STALLED = "com.pietrocode.epubtomp3.flutter_app.CANCEL_STALLED"

        /** Cancels the job writing to an output path; set by the channel layer, called only on the user's tap. */
        @Volatile var cancelStalled: ((String) -> Unit)? = null
        @Volatile var keepAliveTimedOut: (() -> Unit)? = null

        /** Rust liveness JSON of each running job Rust reports as stalled, by output path. */
        private val stalledLiveness = ConcurrentHashMap<String, String>()

        /** Records the latest Rust liveness of [outputPath]; null when the job ends. Never cancels it. */
        fun reportLiveness(outputPath: String, liveness: String?) {
            if (liveness != null && ConversionLivenessJson.isStalled(liveness)) stalledLiveness[outputPath] = liveness
            else stalledLiveness.remove(outputPath)
        }

        private val startGate = ForegroundStartGate()

        fun start(context: Context) {
            startGate.requested()
            try {
                context.applicationContext.startForegroundService(Intent(context.applicationContext, ConversionForegroundService::class.java))
            } catch (error: RuntimeException) {
                startGate.requestFailed()
                throw error
            }
        }

        fun stop(context: Context) {
            if (!startGate.stopNow()) return
            context.applicationContext.stopService(Intent(context.applicationContext, ConversionForegroundService::class.java))
        }
    }
}
