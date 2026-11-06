package io.github.kimcookk.rep_breath

import android.content.Context
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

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

    /** Returns the beat-rhythm settings shape (design §9); missing keys fall back to defaults. */
    fun loadSettings(): Map<String, Any> {
        val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
        return mapOf(
            "exerciseId" to (prefs.getString("exerciseId", "chestPress") ?: "chestPress"),
            "beatIntervalSeconds" to prefs.getInt("beatIntervalTenths", 10) / 10.0,
            "phaseBeatCounts" to decodeBeatCounts(prefs.getString("phaseBeatCounts", null)),
            "countdownSeconds" to prefs.getInt("countdownSeconds", 5),
            "reminderEnabled" to prefs.getBoolean("reminderEnabled", false),
            "breathingCueEnabled" to prefs.getBoolean("breathingCueEnabled", true),
            "guidanceCueEnabled" to prefs.getBoolean("guidanceCueEnabled", true))
    }

    /** Persists the beat-rhythm settings with the iOS clamps; the old duration keys are removed (§7). */
    fun saveSettings(values: Map<*, *>) {
        val interval = (values["beatIntervalSeconds"] as? Number)?.toDouble()
            ?.takeIf { it.isFinite() } ?: 1.0
        val tenths = Math.round(interval.coerceIn(-100.0, 100.0) * 10).toInt().coerceIn(5, 20)
        val countdown = (values["countdownSeconds"] as? Number)?.toDouble()
            ?.takeIf { it.isFinite() }?.let { Math.round(it).toInt().coerceIn(0, 15) } ?: 5
        val edit = context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit()
        edit.putString("exerciseId", values["exerciseId"] as? String ?: "chestPress")
        edit.putInt("beatIntervalTenths", tenths)
        edit.putString("phaseBeatCounts", encodeBeatCounts(values["phaseBeatCounts"]))
        edit.putInt("countdownSeconds", countdown)
        edit.putBoolean("reminderEnabled", values["reminderEnabled"] as? Boolean ?: false)
        edit.putBoolean("breathingCueEnabled", values["breathingCueEnabled"] as? Boolean ?: true)
        edit.putBoolean("guidanceCueEnabled", values["guidanceCueEnabled"] as? Boolean ?: true)
        edit.remove("firstPhaseDuration")
        edit.remove("secondPhaseDuration")
        check(edit.commit()) { "Could not save settings" }
    }

    /** Sanitized {id: [first, second]} (keys 1..64 chars, ≤ 32 entries, beats 1..5) as JSON. */
    private fun encodeBeatCounts(raw: Any?): String {
        val json = JSONObject()
        val map = raw as? Map<*, *> ?: return json.toString()
        for (key in map.keys.filterIsInstance<String>().sorted()) {
            if (json.length() >= 32) break
            if (key.isEmpty() || key.length > 64) continue
            val pair = map[key] as? List<*> ?: continue
            if (pair.size != 2) continue
            val beats = pair.mapNotNull { (it as? Number)?.toDouble()?.takeIf { d -> d.isFinite() } }
                .map { Math.round(it.coerceIn(1.0, 5.0)).toInt() }
            if (beats.size == 2) json.put(key, JSONArray(beats))
        }
        return json.toString()
    }

    /** Parse failure → empty map (never throws). */
    private fun decodeBeatCounts(stored: String?): Map<String, List<Int>> {
        if (stored == null) return emptyMap()
        return try {
            val json = JSONObject(stored)
            val result = mutableMapOf<String, List<Int>>()
            for (key in json.keys()) {
                val array = json.optJSONArray(key) ?: continue
                if (array.length() != 2) continue
                result[key] = listOf(array.getInt(0), array.getInt(1))
            }
            result
        } catch (e: JSONException) {
            emptyMap()
        }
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
