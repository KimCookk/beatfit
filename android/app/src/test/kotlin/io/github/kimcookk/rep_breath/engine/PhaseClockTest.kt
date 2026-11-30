package io.github.kimcookk.rep_breath.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

class PhaseClockTest {
    private val ms = 1_000_000L
    private lateinit var clock: FakeClock
    private lateinit var scheduler: FakeScheduler
    private lateinit var phaseClock: PhaseClock
    private val events = mutableListOf<Pair<DueEvent, Long>>()

    @Before
    fun setUp() {
        clock = FakeClock()
        scheduler = FakeScheduler(clock)
        events.clear()
        phaseClock = PhaseClock(clock, scheduler) { e, t -> events.add(e to t) }
    }

    private fun beatSegment(token: Long, intervalMs: Long, beats: Int): Segment {
        val interval = intervalMs * ms
        return Segment(token, clock.ns, interval, beats, clock.ns + beats * interval)
    }

    @Test
    fun deliversBeatsThenSegmentEndOnTime() {
        phaseClock.armSegment(beatSegment(1, 500, 3))
        scheduler.advanceMs(1499)
        assertEquals(listOf<DueEvent>(DueEvent.Beat(1), DueEvent.Beat(2)), events.map { it.first }.filter { it is DueEvent.Beat })
        assertEquals(setOf(1L), events.map { it.second }.toSet())
        scheduler.advanceMs(1)
        assertEquals(DueEvent.SegmentEnd(clock.ns), events.last().first)
        assertEquals(0, scheduler.pendingCount)
    }

    @Test
    fun beatlessSegmentEmitsOnlyHeartbeatsThenEnd() {
        val len = 2500 * ms
        phaseClock.armSegment(Segment(7, clock.ns, len, 0, clock.ns + len))
        scheduler.advanceMs(2499)
        assertEquals(listOf<DueEvent>(DueEvent.Heartbeat, DueEvent.Heartbeat), events.map { it.first })
        scheduler.advanceMs(1)
        assertEquals(DueEvent.SegmentEnd(clock.ns), events.last().first)
    }

    @Test
    fun beatZeroIsNeverDelivered() {
        phaseClock.armSegment(beatSegment(1, 1000, 2))
        scheduler.runDue()
        assertEquals(emptyList<Any>(), events)
    }

    @Test
    fun rearmingFromInsideTheHandlerKeepsOnlyTheNewTimer() {
        lateinit var self: PhaseClock
        self = PhaseClock(clock, scheduler) { e, t ->
            events.add(e to t)
            if (e is DueEvent.SegmentEnd && t == 1L) self.armSegment(beatSegment(2, 1000, 1))
        }
        self.armSegment(beatSegment(1, 1000, 1))
        scheduler.advanceMs(1000)
        assertEquals(DueEvent.SegmentEnd(clock.ns), events.last().first)
        assertEquals(1, scheduler.pendingCount)
        scheduler.advanceMs(1000)
        assertEquals(listOf(1L, 2L), events.map { it.second }.distinct())
        assertEquals(0, scheduler.pendingCount)
    }

    @Test
    fun cancelStopsAllEvents() {
        phaseClock.armSegment(beatSegment(1, 500, 4))
        scheduler.advanceMs(600)
        val before = events.size
        phaseClock.cancel()
        assertEquals(0, scheduler.pendingCount)
        scheduler.advanceMs(5000)
        assertEquals(before, events.size)
        assertNull(phaseClock.position())
        assertNull(phaseClock.freeze())
    }

    @Test
    fun armingANewSegmentSupersedesTheOld() {
        phaseClock.armSegment(beatSegment(1, 500, 4))
        phaseClock.armSegment(beatSegment(2, 1000, 2))
        scheduler.advanceMs(1000)
        assertEquals(listOf(2L), events.map { it.second }.distinct())
        assertEquals(1, scheduler.pendingCount) // only the new segment's timer is live
    }

    @Test
    fun freezeReportsBeatIndexAndRemainingThenCancels() {
        phaseClock.armSegment(beatSegment(1, 1000, 3))
        scheduler.advanceMs(1400)
        val frozen = phaseClock.freeze()
        assertEquals(FrozenPosition(1, 1600), frozen)
        assertEquals(0, scheduler.pendingCount)
        assertNull(phaseClock.position())
    }

    @Test
    fun freezeAtExactEndClampsToLastBeat() {
        phaseClock.armSegment(beatSegment(1, 1000, 2))
        clock.ns += 2000 * ms
        assertEquals(FrozenPosition(1, 0), phaseClock.freeze())
    }

    @Test
    fun freezeBeforeStartClampsToBeatZero() {
        val seg = Segment(1, clock.ns + 500 * ms, 1000 * ms, 2, clock.ns + 2500 * ms)
        phaseClock.armSegment(seg)
        assertEquals(FrozenPosition(0, 2500), phaseClock.freeze())
    }

    @Test
    fun freezeOnBeatlessSegmentUsesBeatIndexZero() {
        phaseClock.armSegment(Segment(1, clock.ns, 1000 * ms, 0, clock.ns + 1000 * ms))
        scheduler.advanceMs(400)
        assertEquals(FrozenPosition(0, 600), phaseClock.freeze())
    }

    @Test
    fun resumeCursorSkipsAlreadyPlayedBeats() {
        // Re-armed at beat 1 of 3 with lastBeatFired = 1: the next delivered beat is 2.
        val interval = 1000 * ms
        val start = clock.ns - interval
        phaseClock.armSegment(Segment(5, start, interval, 3, start + 3 * interval), lastBeatFired = 1)
        scheduler.advanceMs(1000)
        assertEquals(DueEvent.Beat(2), events.first().first)
        assertNotNull(phaseClock.position())
    }

    @Test
    fun lateWakeUpDeliversSingleHighestBeat() {
        phaseClock.armSegment(beatSegment(1, 500, 6))
        clock.ns += 1700 * ms // everything overdue at once
        scheduler.runDue()
        assertEquals(DueEvent.Beat(3), events.first().first)
    }
}
