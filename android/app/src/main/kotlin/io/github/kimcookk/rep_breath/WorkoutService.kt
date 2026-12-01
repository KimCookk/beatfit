package io.github.kimcookk.rep_breath

import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import io.github.kimcookk.rep_breath.host.EngineHost
import io.github.kimcookk.rep_breath.host.NotificationFactory
import io.github.kimcookk.rep_breath.host.NotificationText
import io.github.kimcookk.rep_breath.host.RepLog
import io.github.kimcookk.rep_breath.host.SessionMediaSession
import io.github.kimcookk.rep_breath.host.Snapshots

/**
 * mediaPlayback foreground service for a session. It owns the notification, the MediaSession and the
 * wake lock, driven by the host's snapshot listener; audio, focus and TTS stay in [EngineHost].
 */
class WorkoutService : Service() {
    companion object {
        const val ACTION_START = "io.github.kimcookk.rep_breath.action.START"
        const val ACTION_PAUSE = "io.github.kimcookk.rep_breath.action.PAUSE"
        const val ACTION_RESUME = "io.github.kimcookk.rep_breath.action.RESUME"
        const val ACTION_STOP = "io.github.kimcookk.rep_breath.action.STOP"
        const val NOTIF_ID = 1001
    }

    private val main = Handler(Looper.getMainLooper())
    private lateinit var factory: NotificationFactory
    private var mediaSession: SessionMediaSession? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastKey: String? = null // main thread only
    private var finished = false
    // Engine thread -> main thread: all service state (notification, MediaSession, wake lock) lives on main.
    private val listener: (Map<String, Any?>) -> Unit = { snapshot -> main.post { onSnapshot(snapshot) } }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        factory = NotificationFactory(this)
        factory.ensureChannel()
        val pm = getSystemService(PowerManager::class.java)
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rep_breath:session").apply { setReferenceCounted(false) }
        RepLog.d { "svc onCreate" }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                // Must reach startForeground within 5 s of startForegroundService: do it first.
                if (mediaSession == null) mediaSession = SessionMediaSession(this)
                val n = factory.build("countdown", NotificationText.of("countdown", "", 0), mediaSession?.token)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                } else {
                    startForeground(NOTIF_ID, n)
                }
                RepLog.d { "svc startForeground type=mediaPlayback" }
                val plan = EngineHost.takePendingPlan()
                if (plan == null) {
                    RepLog.w { "svc start without a pending plan; stopping" }
                    finish()
                    return START_NOT_STICKY
                }
                EngineHost.snapshotListener = listener
                EngineHost.begin(plan)
            }
            ACTION_PAUSE -> EngineHost.pause()
            ACTION_RESUME -> EngineHost.resume()
            ACTION_STOP -> EngineHost.stop()
            else -> if (!EngineHost.isSessionLive()) finish()
        }
        return START_NOT_STICKY
    }

    /** Main thread. */
    private fun onSnapshot(snapshot: Map<String, Any?>) {
        if (finished) return
        val state = Snapshots.state(snapshot)
        val label = snapshot["currentPhaseLabel"] as? String ?: ""
        val reps = (snapshot["repCount"] as? Number)?.toInt() ?: 0
        if (Snapshots.isTerminal(state) || state == "idle") {
            finish()
            return
        }
        if (NotificationText.isActive(state)) acquireWakeLock() else releaseWakeLock()
        val text = NotificationText.of(state, label, reps)
        val key = "$state|$text"
        if (key == lastKey) return
        lastKey = key
        mediaSession?.update(state, label)
        val n = factory.build(state, text, mediaSession?.token)
        getSystemService(NotificationManager::class.java).notify(NOTIF_ID, n)
    }

    private fun acquireWakeLock() {
        val wl = wakeLock ?: return
        if (!wl.isHeld) {
            wl.acquire()
            RepLog.d { "wakelock acquire" }
        }
    }

    private fun releaseWakeLock() {
        val wl = wakeLock ?: return
        if (wl.isHeld) {
            wl.release()
            RepLog.d { "wakelock release" }
        }
    }

    /** Main thread. Idempotent: drops foreground, releases everything, stops the service. */
    private fun finish() {
        if (finished) return
        finished = true
        if (EngineHost.snapshotListener === listener) EngineHost.snapshotListener = null
        releaseWakeLock()
        mediaSession?.release()
        mediaSession = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        RepLog.d { "svc stopForeground+stopSelf" }
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        RepLog.d { "svc onTaskRemoved" }
        EngineHost.stop()
        finish()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (EngineHost.snapshotListener === listener) EngineHost.snapshotListener = null
        releaseWakeLock()
        mediaSession?.release()
        mediaSession = null
        RepLog.d { "svc onDestroy" }
        super.onDestroy()
    }
}
