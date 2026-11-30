package io.github.kimcookk.rep_breath

import android.content.Context
import io.flutter.plugin.common.EventChannel
import io.github.kimcookk.rep_breath.engine.SettingsStore

/**
 * Android is kept compiling only (NFR-11, design Part 6, approach (a) "thin stub").
 * The native engine is NOT ported here. [RepAudio] speaks the new channel contract
 * (design §1.2/§1.3) so Dart round-trips settings and renders a terminal
 * `unsupported` snapshot instead of crashing. No audio engine, foreground service,
 * audio focus, wake-lock, TTS, metronome, Cue, or Phase Clock exists on Android.
 */
object RepAudio {
    private lateinit var settings: SettingsStore
    var events: EventChannel.EventSink? = null

    // The last snapshot, re-emitted when a new listener attaches.
    private var state = "idle"
    private var message: String? = null

    fun attach(appContext: Context) {
        if (::settings.isInitialized) return
        settings = SettingsStore(SharedPreferencesStorage(appContext))
    }

    /** Validated settings in the Dart contract shape (see [SettingsStore]); defaults when nothing is stored. */
    fun loadSettings(): Map<String, Any> = settings.load()

    /** Validates (clamps, drops unknown keys) and replaces the stored `workoutConfig`. */
    fun saveSettings(values: Map<*, *>) {
        settings.save(values.entries.filter { it.key is String }.associate { it.key as String to it.value })
    }

    /**
     * Android cannot run a session and never will, so `start` emits exactly one
     * terminal `unsupported` snapshot (design Part 6, AC-NFR-11.2). It starts no
     * audio engine and no foreground service.
     */
    fun start() {
        state = "unsupported"
        message = "iOS 전용 기능이에요. iOS 기기에서 사용해주세요."
        emit()
    }

    fun pause() = stopped()

    fun resume() = stopped()

    fun stop() = stopped()

    private fun stopped() {
        state = "stopped"
        message = null
        emit()
    }

    /** Streams a SessionSnapshot map matching Dart's SessionSnapshot.fromMap (design §1.3). */
    fun emit() {
        events?.success(
            mapOf(
                "state" to state,
                "repCount" to 0,
                "currentPhaseLabel" to "",
                "isPreview" to false,
                "message" to message))
    }
}
