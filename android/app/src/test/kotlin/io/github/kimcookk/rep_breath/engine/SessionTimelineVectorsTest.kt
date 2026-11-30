package io.github.kimcookk.rep_breath.engine

import io.github.kimcookk.rep_breath.engine.Vectors.assertJson
import org.junit.Assert.assertEquals
import org.junit.Test

/** Runs every shared vector group against the Kotlin port. */
class SessionTimelineVectorsTest {
    private fun long(v: Any?): Long = (v as Number).toLong()
    private fun int(v: Any?): Int = (v as Number).toInt()

    @Suppress("UNCHECKED_CAST")
    private fun map(v: Any?): Map<String, Any?> = v as Map<String, Any?>

    private fun stageJson(s: StartStage): Map<String, Any?> = when (s) {
        StartStage.Reminder -> mapOf("kind" to "reminder")
        is StartStage.Transition -> mapOf("kind" to "transition", "type" to s.type.wire, "durationMs" to s.durationMs)
        is StartStage.Countdown -> mapOf("kind" to "countdown", "seconds" to s.seconds)
    }

    private fun segmentOf(v: Any?): Segment {
        val m = map(v)
        return Segment(long(m["token"]), long(m["startNs"]), long(m["intervalNs"]), int(m["beats"]), long(m["endNs"]))
    }

    private fun cursorOf(v: Any?): ClockCursor {
        val m = map(v)
        return ClockCursor(int(m["lastBeatFired"]), long(m["lastHeartbeatNs"]))
    }

    private fun phaseJson(p: WorkoutPhase) = mapOf(
        "id" to p.id, "type" to p.type.wire, "displayName" to p.displayName, "beatCount" to p.beatCount,
        "breathingCue" to p.breathingCue.wire, "metronomeTickSource" to p.metronomeTickSource,
        "completesRep" to p.completesRep,
    )

    @Test
    fun startSequence() {
        for (c in Vectors.cases("startSequence")) {
            val i = c.inputMap
            val actual = SessionTimeline.startSequence(
                i["reminderPresent"] as Boolean, int(i["countdownSeconds"]), int(i["transitionMs"]), i["isPreview"] as Boolean,
            ).map(::stageJson)
            assertJson(c.name, c.expected, actual)
        }
    }

    @Test
    fun phaseDurationMs() {
        for (c in Vectors.cases("phaseDurationMs")) {
            val i = c.inputMap
            assertEquals(c.name, int(c.expected), SessionTimeline.phaseDurationMs(int(i["beatIntervalMs"]), int(i["beatCount"])))
        }
    }

    @Test
    fun beatDeadlines() {
        for (c in Vectors.cases("beatDeadlines")) {
            val i = c.inputMap
            assertJson(c.name, c.expected, SessionTimeline.beatDeadlines(long(i["startNs"]), long(i["intervalNs"]), int(i["beats"])))
        }
    }

    @Test
    fun due() {
        for (c in Vectors.cases("due")) {
            val i = c.inputMap
            val r = SessionTimeline.due(long(i["nowNs"]), segmentOf(i["segment"]), long(i["currentToken"]), cursorOf(i["cursor"]))
            val event: Map<String, Any?> = when (val e = r.event) {
                DueEvent.None -> mapOf("kind" to "none")
                is DueEvent.Beat -> mapOf("kind" to "beat", "index" to e.index)
                is DueEvent.SegmentEnd -> mapOf("kind" to "segmentEnd", "scheduledEndNs" to e.scheduledEndNs)
                DueEvent.Heartbeat -> mapOf("kind" to "heartbeat")
            }
            val actual = mapOf(
                "event" to event,
                "cursor" to mapOf("lastBeatFired" to r.cursor.lastBeatFired, "lastHeartbeatNs" to r.cursor.lastHeartbeatNs),
                "nextDeadlineNs" to r.nextDeadlineNs,
            )
            assertJson(c.name, c.expected, actual)
        }
    }

    @Test
    fun nextAnchor() {
        for (c in Vectors.cases("nextAnchor")) {
            val i = c.inputMap
            val a = SessionTimeline.nextAnchor(long(i["scheduledEndNs"]), long(i["nowNs"]))
            assertJson(c.name, c.expected, mapOf("anchorNs" to a.anchorNs, "reanchored" to a.reanchored))
        }
    }

    @Test
    fun beatIndex() {
        for (c in Vectors.cases("beatIndex")) {
            val i = c.inputMap
            assertEquals(c.name, int(c.expected), SessionTimeline.beatIndex(long(i["elapsedNs"]), long(i["intervalNs"]), int(i["beats"])))
        }
    }

    @Test
    fun breathingCueShouldFire() {
        for (c in Vectors.cases("breathingCueShouldFire")) {
            val i = c.inputMap
            val cue = BreathingCue.fromWire(i["cue"] as String)!!
            assertEquals(c.name, c.expected, SessionTimeline.breathingCueShouldFire(i["enabled"] as Boolean, cue, int(i["beatIndex"])))
        }
    }

    @Test
    fun acceptsReminderCallback() {
        fun ticket(v: Any?) = map(v).let { StageTicket(long(it["generation"]), long(it["segment"])) }
        for (c in Vectors.cases("acceptsReminderCallback")) {
            val i = c.inputMap
            assertEquals(c.name, c.expected, SessionTimeline.acceptsReminderCallback(ticket(i["ticket"]), ticket(i["current"]), i["inReminder"] as Boolean))
        }
    }

    @Test
    fun reminderStalled() {
        for (c in Vectors.cases("reminderStalled")) {
            val i = c.inputMap
            assertEquals(c.name, c.expected, SessionTimeline.reminderStalled(long(i["lastActivityNs"]), long(i["nowNs"])))
        }
    }

    @Test
    fun constants() {
        val k = Vectors.constants()
        assertEquals(long(k["heartbeatNs"]), SessionTimeline.HEARTBEAT_NS)
        assertEquals(long(k["reanchorThresholdNs"]), SessionTimeline.REANCHOR_THRESHOLD_NS)
        assertEquals(int(k["reminderMaxMessages"]), SessionTimeline.REMINDER_MAX_MESSAGES)
        assertEquals(int(k["reminderMaxMessageChars"]), SessionTimeline.REMINDER_MAX_MESSAGE_CHARS)
        assertEquals(long(k["reminderStallTimeoutNs"]), SessionTimeline.REMINDER_STALL_TIMEOUT_NS)
        assertEquals(int(k["reminderCeilingMs"]), SessionTimeline.REMINDER_CEILING_MS)
        assertEquals((k["reminderCueGapSeconds"] as Number).toDouble(), SessionTimeline.REMINDER_CUE_GAP_SECONDS, 0.0)
    }

    @Test
    fun validatePlan() {
        for (c in Vectors.cases("validatePlan")) {
            val actual: Map<String, Any?> = when (val r = SessionTimeline.validatePlan(c.inputMap)) {
                is PlanResult.Success -> mapOf(
                    "ok" to mapOf(
                        "beatIntervalMs" to r.plan.beatIntervalMs, "countdownSeconds" to r.plan.countdownSeconds,
                        "transitionMs" to r.plan.transitionMs, "breathingCueEnabled" to r.plan.breathingCueEnabled,
                        "reminderEnabled" to r.plan.reminderEnabled, "reminderMessages" to r.plan.reminderMessages,
                        "isPreview" to r.plan.isPreview, "phases" to r.plan.phases.map(::phaseJson),
                    ),
                )
                is PlanResult.Failure -> mapOf("rejected" to r.rejection.description)
            }
            assertJson(c.name, c.expected, actual)
        }
    }

    @Test
    fun validatedSettings() {
        for (c in Vectors.cases("validatedSettings")) {
            assertJson(c.name, c.expected, SessionTimeline.validatedSettings(c.inputMap))
        }
    }

    @Test
    fun sinoKorean() {
        for (c in Vectors.cases("sinoKorean")) assertEquals(c.name, c.expected, KoreanNumbers.sinoKorean(int(c.inputMap["value"])))
    }

    @Test
    fun ordinal() {
        for (c in Vectors.cases("ordinal")) assertEquals(c.name, c.expected, KoreanNumbers.ordinal(int(c.inputMap["value"])))
    }
}
