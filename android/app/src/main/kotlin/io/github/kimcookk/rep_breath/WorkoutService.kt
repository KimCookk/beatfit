package io.github.kimcookk.rep_breath

import android.content.Context
import io.flutter.plugin.common.EventChannel

/**
 * Android is kept compiling only (NFR-11, design Part 6, approach (a) "thin stub").
 * The native engine is NOT ported here. [RepAudio] speaks the new channel contract
 * (design §1.2/§1.3) so Dart round-trips settings and renders a terminal
 * `unsupported` snapshot instead of crashing. No audio engine, foreground service,
 * audio focus, wake-lock, TTS, metronome, Cue, or Phase Clock exists on Android.
 */
object RepAudio {
    private lateinit var context: Context
    var events: EventChannel.EventSink? = null

    // The last snapshot, re-emitted when a new listener attaches.
    private var state = "idle"
    private var message: String? = null

    fun attach(appContext: Context) {
        if (::context.isInitialized) return
        context = appContext.applicationContext
    }

    /** Returns the new five-field settings shape; missing keys fall back to defaults. */
    fun loadSettings(): Map<String, Any> {
        val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
        return mapOf(
            "exerciseId" to (prefs.getString("exerciseId", "chestPress") ?: "chestPress"),
            "firstPhaseDuration" to prefs.getInt("firstPhaseDuration", 2),
            "secondPhaseDuration" to prefs.getInt("secondPhaseDuration", 3),
            "reminderEnabled" to prefs.getBoolean("reminderEnabled", false),
            "breathingCueEnabled" to prefs.getBoolean("breathingCueEnabled", true))
    }

    /** Persists the new five-field settings shape; old keys are never written. */
    fun saveSettings(values: Map<*, *>) {
        val edit = context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit()
        edit.putString("exerciseId", values["exerciseId"] as? String ?: "chestPress")
        edit.putInt("firstPhaseDuration", (values["firstPhaseDuration"] as? Number)?.toInt() ?: 2)
        edit.putInt("secondPhaseDuration", (values["secondPhaseDuration"] as? Number)?.toInt() ?: 3)
        edit.putBoolean("reminderEnabled", values["reminderEnabled"] as? Boolean ?: false)
        edit.putBoolean("breathingCueEnabled", values["breathingCueEnabled"] as? Boolean ?: true)
        check(edit.commit()) { "Could not save settings" }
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
                "remainingSecondsInPhase" to 0,
                "phaseDurationSeconds" to 0,
                "isPreview" to false,
                "message" to message))
    }
}
