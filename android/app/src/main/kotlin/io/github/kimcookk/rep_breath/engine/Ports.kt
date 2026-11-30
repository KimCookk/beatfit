package io.github.kimcookk.rep_breath.engine

// Interfaces the engine talks to. Real implementations (SoundPool, TextToSpeech, Handler timers, the
// EventChannel sink) arrive in phase 2; phase 1 tests inject fakes. None of these may import android.*
// here, and the engine never branches on an exercise id.
//
// Threading: every call into the engine, PhaseClock and ReminderSpeaker happens on ONE engine thread.
// Implementations that receive callbacks on other threads (TTS listeners, audio focus) must re-post them
// to that thread before touching the engine.

/** Monotonic nanosecond clock (System.nanoTime) plus the wall clock used only for snapshot epoch fields. */
interface Clock {
    fun nowNs(): Long
    fun epochMs(): Long
}

interface Cancellable {
    fun cancel()
}

/** One-shot timer. [schedule] runs [task] once on the engine thread at monotonic time [atNs] (or right away if past). */
interface Scheduler {
    fun schedule(atNs: Long, task: Runnable): Cancellable
}

/** Metronome ticks. An empty or unknown [source] is a silent no-op, never an error. */
interface TickPlayer {
    fun tick(source: String)
    fun stopAll()
}

/** One-shot breathing cues; hold/none are no-ops. */
interface CuePlayer {
    fun fire(cue: BreathingCue)
    fun stopAll()
}

/** Korean voice guide: reminder cues (via [reminder]), countdown numbers and rep counts. */
interface Voice {
    val reminder: ReminderSpeaker
    val hasKoreanVoice: Boolean
    fun speakCountdownNumber(n: Int)
    fun speakRepCount(count: Int)

    /** Clears reminder tracking, then silences everything. */
    fun stopSpeaking()
}

/** Receives every SessionSnapshot map, shaped exactly as Dart's `SessionSnapshot.fromMap` decodes it. */
interface Emitter {
    fun emit(snapshot: Map<String, Any?>)
}
