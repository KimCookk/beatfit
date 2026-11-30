package io.github.kimcookk.rep_breath.engine

import org.junit.Assert.assertEquals
import org.junit.Test

/** Cases JSON cannot carry (NaN, Infinity) and saturation at the Long limits. */
class SessionTimelineEdgeTest {
    private fun phase() = mapOf(
        "type" to "active", "breathingCue" to "inhale", "beatCount" to 2,
    )

    private fun plan(vararg extra: Pair<String, Any?>): Map<String, Any?> =
        mapOf("beatIntervalSeconds" to 1.0, "phases" to listOf(phase())) + extra.toMap()

    private fun rejection(map: Map<String, Any?>): String =
        (SessionTimeline.validatePlan(map) as PlanResult.Failure).rejection.description

    @Test
    fun deltaNsIsSignedAndSaturating() {
        assertEquals(5L, SessionTimeline.deltaNs(15, 10))
        assertEquals(-5L, SessionTimeline.deltaNs(10, 15))
        assertEquals(Long.MAX_VALUE, SessionTimeline.deltaNs(Long.MAX_VALUE, -1))
        assertEquals(-Long.MAX_VALUE, SessionTimeline.deltaNs(-1, Long.MAX_VALUE))
        assertEquals(0L, SessionTimeline.deltaNs(7, 7))
    }

    @Test
    fun nextDeadlineSaturatesInsteadOfWrapping() {
        val seg = Segment(1, Long.MAX_VALUE - 10, Long.MAX_VALUE / 2, 3, Long.MAX_VALUE)
        val cursor = ClockCursor(1, Long.MAX_VALUE - 5)
        assertEquals(Long.MAX_VALUE, SessionTimeline.nextDeadline(seg, cursor))
        assertEquals(listOf(Long.MAX_VALUE, Long.MAX_VALUE), SessionTimeline.beatDeadlines(Long.MAX_VALUE, Long.MAX_VALUE, 2))
    }

    @Test
    fun nanAndInfiniteIntervalsAreRejected() {
        assertEquals("invalid beatIntervalSeconds", rejection(plan("beatIntervalSeconds" to Double.NaN)))
        assertEquals("invalid beatIntervalSeconds", rejection(plan("beatIntervalSeconds" to Double.POSITIVE_INFINITY)))
        assertEquals("invalid transitionIntervalSeconds", rejection(plan("transitionIntervalSeconds" to Double.NaN)))
        assertEquals("invalid countdownSeconds", rejection(plan("countdownSeconds" to Double.POSITIVE_INFINITY)))
        assertEquals("invalid beatCount", rejection(plan("phases" to listOf(phase() + ("beatCount" to Double.NaN)))))
    }

    @Test
    fun longAndFloatNumbersAreNumbers() {
        val r = SessionTimeline.validatePlan(plan("beatIntervalSeconds" to 1, "countdownSeconds" to 3L)) as PlanResult.Success
        assertEquals(1000, r.plan.beatIntervalMs)
        assertEquals(3, r.plan.countdownSeconds)
    }

    @Test
    fun nonFiniteSettingsFallBackToDefaults() {
        val out = SessionTimeline.validatedSettings(
            mapOf("beatIntervalSeconds" to Double.NaN, "countdownSeconds" to Double.POSITIVE_INFINITY, "runningCadence" to Double.NaN),
        )
        assertEquals(1.0, out["beatIntervalSeconds"])
        assertEquals(5, out["countdownSeconds"])
        assertEquals(170, out["runningCadence"])
        val huge = SessionTimeline.validatedSettings(
            mapOf("phaseBeatCounts" to mapOf("a" to listOf(Double.POSITIVE_INFINITY, 2), "b" to listOf(1e300, -1e300))),
        )
        @Suppress("UNCHECKED_CAST")
        val counts = huge["phaseBeatCounts"] as Map<String, List<Int>>
        assertEquals(setOf("b"), counts.keys)
        assertEquals(listOf(5, 1), counts["b"])
    }

    @Test
    fun wrongTypedTogglesAreNotCoerced() {
        val out = SessionTimeline.validatedSettings(mapOf("reminderEnabled" to 1, "breathingCueEnabled" to 0))
        assertEquals(false, out["reminderEnabled"])
        assertEquals(true, out["breathingCueEnabled"])
    }

    @Test
    fun roundHalfAwayMatchesSwiftRounded() {
        assertEquals(3.0, SessionTimeline.roundHalfAway(2.5), 0.0)
        assertEquals(-3.0, SessionTimeline.roundHalfAway(-2.5), 0.0)
        assertEquals(0.0, SessionTimeline.roundHalfAway(0.49999999999999994), 0.0)
        assertEquals(2.0, SessionTimeline.roundHalfAway(2.4), 0.0)
    }

    @Test
    fun characterCountUsesGraphemeClusters() {
        assertEquals(3, SessionTimeline.characterCount("가나다"))
        assertEquals(1, SessionTimeline.characterCount("e\u0301"))
        assertEquals(0, SessionTimeline.characterCount(""))
    }
}
