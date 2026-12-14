package com.dailyrun.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/** Collects fixes independently of the Flutter Activity. The main looper owns the queue. */
class WorkoutLocationService : Service(), LocationListener {
    companion object {
        private const val NOTIFICATION_ID = 6021
        private const val CHANNEL_ID = "workout_tracking"
        private const val MAX_PENDING_FIXES = 16384
        private val pending = ArrayDeque<Map<String, Any?>>()
        private var instance: WorkoutLocationService? = null
        private var startup: ((String?) -> Unit)? = null
        var onFixAvailable: (() -> Unit)? = null

        fun start(context: Context, onReady: (String?) -> Unit) {
            if (startup != null || instance?.recording == true) {
                onReady("定位服务已在运行")
                return
            }
            pending.clear()
            startup = onReady
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, WorkoutLocationService::class.java),
                )
            } catch (error: Exception) {
                completeStartup(error.message ?: "无法启动定位服务")
            }
        }

        fun stop() {
            instance?.stopRecording()
            completeStartup("定位启动已取消")
        }

        fun drain(): List<Map<String, Any?>> =
            pending.toList().also { pending.clear() }

        private fun completeStartup(error: String?) {
            val callback = startup
            startup = null
            callback?.invoke(error)
        }
    }

    private val locationManager by lazy { getSystemService(LocationManager::class.java) }
    private val handler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var recording = false
    private val renewWakeLock = object : Runnable {
        override fun run() {
            if (!recording) return
            // Bound each acquisition so an interrupted service cannot keep the CPU awake forever.
            wakeLock?.acquire(15 * 60 * 1000L)
            handler.postDelayed(this, 10 * 60 * 1000L)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    @SuppressLint("MissingPermission")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        try {
            ServiceCompat.startForeground(
                this, NOTIFICATION_ID, recordingNotification(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
            if (startup == null) {
                stopRecording()
                return START_NOT_STICKY
            }
            val precise = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
                PackageManager.PERMISSION_GRANTED
            val provider = when {
                precise && locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER) ->
                    LocationManager.GPS_PROVIDER
                locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER) ->
                    LocationManager.NETWORK_PROVIDER
                else -> error("请打开系统定位并允许精确位置")
            }
            locationManager.requestLocationUpdates(provider, 2000L, 3f, this, Looper.getMainLooper())
            recording = true
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "DailyRun:Workout")
                .apply { setReferenceCounted(false) }
            renewWakeLock.run()
            completeStartup(null)
        } catch (error: Exception) {
            completeStartup(error.message ?: "无法开始定位记录")
            stopRecording()
        }
        return START_NOT_STICKY
    }

    override fun onLocationChanged(location: Location) {
        if (!recording || !location.hasAccuracy()) return
        if (pending.size == MAX_PENDING_FIXES) pending.removeFirst()
        pending.addLast(mapOf(
            "lat" to location.latitude,
            "lng" to location.longitude,
            "ts" to location.time,
            "accuracy" to location.accuracy.toDouble(),
            "speed" to if (location.hasSpeed()) location.speed.toDouble() else null,
            "speedAccuracy" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                location.hasSpeedAccuracy()) location.speedAccuracyMetersPerSecond.toDouble() else null,
        ))
        onFixAvailable?.invoke()
    }

    override fun onProviderEnabled(provider: String) = Unit
    override fun onProviderDisabled(provider: String) = Unit
    @Deprecated("Required by older Android versions")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit

    private fun releaseLocation() {
        recording = false
        handler.removeCallbacks(renewWakeLock)
        try {
            locationManager.removeUpdates(this)
        } catch (_: SecurityException) {
            // Location permission may have been revoked during the workout.
        } finally {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock = null
        }
    }

    private fun stopRecording() {
        releaseLocation()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        releaseLocation()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun recordingNotification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "运动记录", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("正在记录运动")
            .setContentText("点此回到运动页")
            .setContentIntent(PendingIntent.getActivity(this, 0, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .setOngoing(true)
            .setSilent(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }
}
