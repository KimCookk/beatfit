package io.github.kimcookk.rep_breath.engine

/** Position of the armed segment captured by [PhaseClock.freeze]. */
data class FrozenPosition(
    val beatIndex: Int, // 0-based; 0 for beat-less segments
    val remainingMs: Long, // >= 0
)

/** Live read for the snapshot: the armed segment plus the monotonic time it was read at. */
data class SegmentPosition(val segment: Segment, val nowNs: Long)

/**
 * Port of iOS `PhaseClock` minus the keep-alive audio. Walks one [Segment] (beats, end, >= 1 Hz heartbeat)
 * through the pure [SessionTimeline.due], using a one-shot timer from [Scheduler]. Engine-thread confined:
 * [Scheduler] runs tasks on that thread, so [onEvent] is called there too. [onEvent] receives the token of
 * the segment that produced the event; the engine drops events whose token is not current.
 */
class PhaseClock(
    private val clock: Clock,
    private val scheduler: Scheduler,
    private val onEvent: (DueEvent, Long) -> Unit,
) {
    private var segment: Segment? = null
    private var cursor = ClockCursor(0, 0)
    private var timer: Cancellable? = null
    private var timerEpoch = 0L // identifies the live timer; a task from an older timer is ignored
    private var currentToken = 0L // 0 means not armed

    fun armSegment(segment: Segment, lastBeatFired: Int = 0) {
        cancelTimer()
        this.segment = segment
        currentToken = segment.token
        cursor = ClockCursor(lastBeatFired, clock.nowNs())
        scheduleAt(SessionTimeline.nextDeadline(segment, cursor))
    }

    fun cancel() {
        cancelTimer()
        currentToken = 0
        segment = null
    }

    /** Position of the armed segment, then cancel. Null iff not armed. */
    fun freeze(): FrozenPosition? {
        val seg = segment
        val armed = currentToken != 0L && seg != null
        val nowNs = clock.nowNs()
        cancel()
        if (!armed || seg == null) return null
        val lenNs = maxOf(0L, SessionTimeline.deltaNs(seg.endNs, seg.startNs))
        val elapsedNs = maxOf(0L, minOf(SessionTimeline.deltaNs(nowNs, seg.startNs), lenNs - 1))
        val beatIndex = if (seg.beats > 0) SessionTimeline.beatIndex(elapsedNs, seg.intervalNs, seg.beats) else 0
        val remainingMs = maxOf(0L, SessionTimeline.deltaNs(seg.endNs, nowNs) / 1_000_000)
        return FrozenPosition(beatIndex, remainingMs)
    }

    /** Live read for the snapshot. Null iff not armed. */
    fun position(): SegmentPosition? {
        val seg = segment
        if (currentToken == 0L || seg == null) return null
        return SegmentPosition(seg, clock.nowNs())
    }

    private fun scheduleAt(deadlineNs: Long) {
        val epoch = ++timerEpoch
        timer = scheduler.schedule(deadlineNs) { fire(epoch) }
    }

    private fun cancelTimer() {
        timer?.cancel()
        timer = null
        timerEpoch++ // any task already queued for the old timer becomes inert
    }

    private fun fire(epoch: Long) {
        if (epoch != timerEpoch) return
        val seg = segment ?: return
        val r = SessionTimeline.due(clock.nowNs(), seg, currentToken, cursor)
        cursor = r.cursor // 1. bookkeeping first
        val token = currentToken
        timer = null
        r.nextDeadlineNs?.let { scheduleAt(it) } // 2. reschedule before delivering: the handler may re-arm or cancel
        if (r.event != DueEvent.None) onEvent(r.event, token) // 3. deliver
    }
}
