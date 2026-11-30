package io.github.kimcookk.rep_breath.host

import io.github.kimcookk.rep_breath.engine.BreathingCue

/** Pure mapping from engine sources/cues to the rendered WAV asset names. */
object SoundKeyMap {
    val allNames = listOf("tick_active", "tick_return", "inhale", "exhale")

    /** Tick source ("tick_active", "tick_return") -> asset name; blank or unknown -> null (silent no-op). */
    fun tickName(source: String): String? = when (source) {
        "tick_active", "tick_return" -> source
        else -> null
    }

    /** Inhale/exhale play; hold/none are no-ops. */
    fun cueName(cue: BreathingCue): String? = when (cue) {
        BreathingCue.INHALE -> "inhale"
        BreathingCue.EXHALE -> "exhale"
        BreathingCue.HOLD, BreathingCue.NONE -> null
    }

    fun assetPath(name: String): String = "assets/audio/rendered/$name.wav"
}
