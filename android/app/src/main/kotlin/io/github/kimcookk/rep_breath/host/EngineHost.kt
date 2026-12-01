package io.github.kimcookk.rep_breath.host

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.EventChannel
import io.github.kimcookk.rep_breath.SharedPreferencesStorage
import io.github.kimcookk.rep_breath.engine.Emitter
import io.github.kimcookk.rep_breath.engine.SettingsStore
import io.github.kimcookk.rep_breath.engine.WorkoutEngine

/**
 * Process-singleton owner of the engine. A dedicated HandlerThread owns ALL engine state and timers; callers
 * (MethodChannel handlers, service, MediaSession, notification actions) post and return. Snapshots go to the
 * Flutter sink on the main thread only. A recreated Activity just re-attaches a sink.
 */
object EngineHost {
    private const val TTS_INIT_WAIT_MS = 5_000L
    private const val TTS_POLL_MS = 50L
    private const val SOUND_LOAD_WAIT_MS = 1_500L
    private const val SOUND_POLL_MS = 20L
    private const val TTS_IDLE_RELEASE_MS = 60_000L

    private lateinit var appContext: Context
    private lateinit var thread: HandlerThread
    lateinit var handler: Handler
        private set
    private val main = Handler(Looper.getMainLooper())
    lateinit var settings: SettingsStore
        private set

    // Engine-thread state.
    private var clock: HostClock? = null
    private var voice: VoiceGuide? = null
    private var session: Session? = null
    @Volatile private var beginToken = 0L

    // Main-thread state.
    private var sink: EventChannel.EventSink? = null

    @Volatile private var lastSnapshot: Map<String, Any?> = Snapshots.idle

    /** Called on the engine thread for every snapshot, before it is forwarded to Flutter (service hook). */
    /** Plan handed from the start tap to the service; consumed once by [takePendingPlan]. */
    @Volatile private var pendingPlan: Map<String, Any?>? = null

    fun setPendingPlan(plan: Map<String, Any?>) { pendingPlan = plan }

    @Synchronized fun takePendingPlan(): Map<String, Any?>? = pendingPlan.also { pendingPlan = null }

    /** True while the last snapshot is neither idle nor terminal. */
    fun isSessionLive(): Boolean {
        val st = Snapshots.state(lastSnapshot)
        return !(Snapshots.isTerminal(st) || st == "idle")
    }

    /** Engine thread: true while an old session is torn down for a new start (its stopped snapshot is not emitted). */
    private var replacing = false

    @Volatile var snapshotListener: ((Map<String, Any?>) -> Unit)? = null

    private class Session(val id: Long, val sounds: SoundBank, val engine: WorkoutEngine, val focus: FocusController) {
        var released = false
    }

    private var sessionSeq = 0L

    @Synchronized
    fun attach(context: Context) {
        if (::appContext.isInitialized) return
        appContext = context.applicationContext
        settings = SettingsStore(SharedPreferencesStorage(appContext))
        thread = HandlerThread("rep_breath.engine", Process.THREAD_PRIORITY_AUDIO).also { it.start() }
        handler = Handler(thread.looper)
        clock = HostClock(handler)
        handler.post {
            voice = VoiceGuide(appContext, handler) { message -> session?.engine?.fail(message) }.also { it.ensureCreated() }
            scheduleTtsIdleRelease()
        }
        RepLog.d { "host attached; engine thread=${thread.name}" }
    }

    // MARK: Event sink (main thread)

    fun attachSink(s: EventChannel.EventSink) {
        sink = s
        s.success(HashMap(lastSnapshot)) // re-emit the current snapshot to the new listener
    }

    fun detachSink(s: EventChannel.EventSink?) {
        if (s == null || sink === s) sink = null
    }

    private val emitter = object : Emitter {
      override fun emit(snapshot: Map<String, Any?>) {
        if (replacing) return
        val copy = HashMap(snapshot)
        lastSnapshot = copy
        val st = Snapshots.state(copy)
        RepLog.d { "snapshot state=$st phase=${copy["currentPhaseLabel"]} beat=${copy["currentBeat"]}/${copy["beatTotal"]} rep=${copy["repCount"]}" }
        snapshotListener?.invoke(copy)
        main.post { sink?.success(HashMap(copy)) }
        if (Snapshots.isTerminal(st)) {
            val s = session
            if (s != null) handler.post { releaseSession(s) }
        }
      }
    }

    // MARK: Control (any thread; returns immediately)

    fun begin(arguments: Map<String, Any?>) {
        val token = beginTokenAtomic()
        handler.post { beginOnEngine(arguments, token, System.nanoTime() / 1_000_000 + TTS_INIT_WAIT_MS) }
    }

    @Synchronized private fun beginTokenAtomic(): Long { beginToken += 1; return beginToken }

    private fun beginOnEngine(arguments: Map<String, Any?>, token: Long, deadlineMs: Long, first: Boolean = true) {
        if (token != beginToken) return // superseded by a stop/another start
        val v = voice ?: return
        idleRelease?.let { handler.removeCallbacks(it) }
        v.ensureCreated()
        if (!v.ready && System.nanoTime() / 1_000_000 < deadlineMs) {
            handler.postDelayed({ beginOnEngine(arguments, token, deadlineMs, false) }, TTS_POLL_MS)
            return
        }
        session?.let { old ->
            replacing = true
            old.engine.stop()
            replacing = false
            releaseSession(old)
        }
        idleRelease?.let { handler.removeCallbacks(it) }
        val c = clock ?: return
        val sounds = SoundBank(appContext)
        // Start only once SoundPool has loaded (previews fire a tick and cue at t=0), capped so a slow load can't stall.
        waitForSoundsThenStart(arguments, token, v, c, sounds, System.nanoTime() / 1_000_000 + SOUND_LOAD_WAIT_MS)
    }

    private fun waitForSoundsThenStart(
        arguments: Map<String, Any?>, token: Long, v: VoiceGuide, c: HostClock, sounds: SoundBank, deadlineMs: Long,
    ) {
        if (token != beginToken) { // stopped or superseded while loading
            sounds.release()
            if (session == null) scheduleTtsIdleRelease()
            return
        }
        if (!sounds.allLoaded && System.nanoTime() / 1_000_000 < deadlineMs) {
            handler.postDelayed({ waitForSoundsThenStart(arguments, token, v, c, sounds, deadlineMs) }, SOUND_POLL_MS)
            return
        }
        if (!sounds.allLoaded) RepLog.w { "soundpool not fully loaded after ${SOUND_LOAD_WAIT_MS}ms; starting anyway" }
        val engine = WorkoutEngine(c, c, LoggingTickPlayer(sounds, c), sounds, v, emitter)
        val id = ++sessionSeq
        val focus = FocusController(appContext, handler) { if (session?.id == id) engine.pause() }
        val s = Session(id, sounds, engine, focus)
        session = s
        focus.start()
        v.sessionActive = true
        RepLog.d { "session begin id=${s.id} ttsReady=${v.ready} koKR=${v.hasKoreanVoice}" }
        engine.start(arguments)
    }

    private var idleRelease: Runnable? = null

    /** Engine thread: drop the TextToSpeech binding after a quiet minute; the next begin recreates it. */
    private fun scheduleTtsIdleRelease() {
        idleRelease?.let { handler.removeCallbacks(it) }
        val r = Runnable { if (session == null) voice?.shutdown() }
        idleRelease = r
        handler.postDelayed(r, TTS_IDLE_RELEASE_MS)
    }

    fun pause() = post { session?.engine?.pause() }

    fun resume() = post {
        session?.let { it.focus.beforeResume(); it.engine.resume() }
    }

    fun stop() {
        synchronized(this) { beginToken += 1 } // cancels a start that is still waiting for TTS
        post {
            val s = session
            if (s != null) s.engine.stop() else emitter.emit(Snapshots.stoppedMap())
        }
    }

    fun requestSnapshot() = post {
        val s = session
        // With no session, replay straight to Flutter: going through the emitter would show the service a stale terminal state.
        if (s != null) s.engine.emitCurrentSnapshot() else { val copy = HashMap(lastSnapshot); main.post { sink?.success(copy) } }
    }

    private fun post(block: () -> Unit) {
        if (!::handler.isInitialized) return
        handler.post(block)
    }

    // MARK: Teardown (engine thread)

    private fun releaseSession(s: Session) {
        if (s.released) return
        s.released = true
        s.sounds.release()
        s.focus.release()
        if (session === s) {
            session = null
            voice?.sessionActive = false
            scheduleTtsIdleRelease()
        }
        RepLog.d { "session released id=${s.id}" }
    }
}
