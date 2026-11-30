package io.github.kimcookk.rep_breath.engine

/**
 * Minimal speech sink the [ReminderSpeaker] drives. The real implementation (phase 2) wraps TextToSpeech;
 * tests use a fake. Handles are opaque identities compared with `===`.
 */
interface ReminderSpeechOutput {
    /** Flush everything queued or speaking, immediately. */
    fun stopImmediately()

    /** Enqueue ONE utterance after whatever is queued; [postDelaySeconds] of silence follows it. */
    fun enqueue(text: String, postDelaySeconds: Double): Any
}

class ReminderCallbacks(
    val cueStarted: (Int) -> Unit, // 0-based index of the message that began speaking
    val progressed: () -> Unit, // any speech progress for a tracked utterance (liveness)
    val finished: () -> Unit, // the LAST message's completion, the only completion signal
)

/**
 * Port of iOS `ReminderSpeaker`. Single-thread confined (the engine thread). Plays messages as separate
 * queued utterances with a gap between cues and reports completion ONLY from the last utterance's real
 * completion. The last cue gets no post-delay. No timer, no estimate.
 */
class ReminderSpeaker(private val output: ReminderSpeechOutput) {
    private var handles: List<Any> = emptyList()
    private var callbacks: ReminderCallbacks? = null
    var isPlaying: Boolean = false
        private set

    /** Flushes earlier playback once, then enqueues every message in order; every cue but the last has the gap. */
    fun play(messages: List<String>, callbacks: ReminderCallbacks) {
        stop()
        if (messages.isEmpty()) return
        val last = messages.size - 1
        handles = messages.mapIndexed { i, text ->
            output.enqueue(text, if (i < last) SessionTimeline.REMINDER_CUE_GAP_SECONDS else 0.0)
        }
        this.callbacks = callbacks
        isPlaying = true
    }

    /** Clears tracking FIRST, then flushes, so a cancel/finish produced by the flush finds nothing tracked. */
    fun stop() {
        handles = emptyList()
        callbacks = null
        isPlaying = false
        output.stopImmediately()
    }

    fun didStart(handle: Any) {
        val i = index(handle)
        val cb = callbacks
        if (i < 0 || cb == null) return
        cb.cueStarted(i)
        cb.progressed()
    }

    fun didProgress(handle: Any) {
        if (index(handle) < 0) return
        callbacks?.progressed?.invoke()
    }

    fun didFinish(handle: Any) {
        val i = index(handle)
        val cb = callbacks
        if (i < 0 || cb == null) return
        if (i != handles.size - 1) {
            cb.progressed()
            return
        }
        handles = emptyList()
        callbacks = null
        isPlaying = false
        cb.finished()
    }

    /** Always ignored: a cancel only follows our own flush; a spontaneous cancel is covered by the stall watchdog. */
    @Suppress("UNUSED_PARAMETER")
    fun didCancel(handle: Any) {}

    private fun index(handle: Any): Int = handles.indexOfFirst { it === handle }
}
