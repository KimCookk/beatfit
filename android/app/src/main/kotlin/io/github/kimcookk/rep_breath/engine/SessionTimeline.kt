package io.github.kimcookk.rep_breath.engine

import java.text.BreakIterator

// Line-for-line port of `SessionTimeline` and its contract types from ios/Runner/AppDelegate.swift.
// Pure Kotlin: no android.* imports, no clock reads, no logging.
//
// Clock times are Long nanoseconds on a monotonic base. Swift uses UInt64; here every sum saturates at
// Long.MAX_VALUE and every difference goes through [SessionTimeline.deltaNs], so nothing can overflow.

/** PhaseType wire names. The engine never branches on an exercise id, only on these shapes. */
enum class PhaseType(val wire: String) {
    ACTIVE("active"),
    RETURN_MOVEMENT("returnMovement"),
    BREATHING_PREPARATION("breathingPreparation");

    companion object {
        fun fromWire(raw: String): PhaseType? = values().firstOrNull { it.wire == raw }
    }
}

enum class BreathingCue(val wire: String) {
    INHALE("inhale"),
    EXHALE("exhale"),
    HOLD("hold"),
    NONE("none");

    companion object {
        fun fromWire(raw: String): BreathingCue? = values().firstOrNull { it.wire == raw }
    }
}

enum class TransitionType(val wire: String) {
    AFTER_REMINDER("afterReminder"),
    BEFORE_WORKOUT("beforeWorkout"),
}

data class WorkoutPhase(
    val id: String,
    val type: PhaseType,
    val displayName: String,
    val beatCount: Int,
    val breathingCue: BreathingCue,
    val metronomeTickSource: String,
    val completesRep: Boolean,
)

data class DecodedPlan(
    val beatIntervalMs: Int,
    val countdownSeconds: Int,
    val transitionMs: Int,
    val phases: List<WorkoutPhase>,
    val breathingCueEnabled: Boolean,
    val reminderEnabled: Boolean,
    val reminderMessages: List<String>, // ordered, trimmed, non-blank; empty = no reminder
    val isPreview: Boolean,
)

/** [key] is the offending wire key, e.g. `PlanRejection(Kind.INVALID, "beatIntervalSeconds")`. */
data class PlanRejection(val kind: Kind, val key: String) : Exception("${kind.wire} $key") {
    enum class Kind(val wire: String) { MISSING("missing"), INVALID("invalid") }

    val description: String get() = "${kind.wire} $key"
}

sealed class PlanResult {
    data class Success(val plan: DecodedPlan) : PlanResult()
    data class Failure(val rejection: PlanRejection) : PlanResult()
}

sealed class StartStage {
    object Reminder : StartStage() {
        override fun toString() = "Reminder"
    }

    data class Transition(val type: TransitionType, val durationMs: Int) : StartStage()
    data class Countdown(val seconds: Int) : StartStage()
}

/**
 * All times are monotonic-clock nanoseconds. Beat-less segments (transition, reminder watchdog) have
 * beats == 0 and intervalNs == endNs - startNs. Beat segments have intervalNs > 0.
 */
data class Segment(
    val token: Long, // segmentToken at arm time
    val startNs: Long,
    val intervalNs: Long,
    val beats: Int,
    val endNs: Long,
)

sealed class DueEvent {
    object None : DueEvent() {
        override fun toString() = "None"
    }

    data class Beat(val index: Int) : DueEvent()
    data class SegmentEnd(val scheduledEndNs: Long) : DueEvent()
    object Heartbeat : DueEvent() {
        override fun toString() = "Heartbeat"
    }
}

/** lastBeatFired: 0-based index of the last beat delivered. lastHeartbeatNs: uptime of the last heartbeat. */
data class ClockCursor(val lastBeatFired: Int, val lastHeartbeatNs: Long)

/** `nextDeadlineNs` is computed from the updated cursor; null = do not reschedule. */
data class DueResult(val event: DueEvent, val cursor: ClockCursor, val nextDeadlineNs: Long?)

data class Anchor(val anchorNs: Long, val reanchored: Boolean)

/** Identity of the stage a reminder callback was captured for. */
data class StageTicket(val generation: Long, val segment: Long)

object SessionTimeline {
    const val HEARTBEAT_NS: Long = 1_000_000_000L
    const val REANCHOR_THRESHOLD_NS: Long = 250_000_000L

    // Reminder bounds + watchdog.
    const val REMINDER_MAX_MESSAGES = 8
    const val REMINDER_MAX_MESSAGE_CHARS = 120
    const val REMINDER_STALL_TIMEOUT_NS: Long = 30_000_000_000L
    const val REMINDER_CEILING_MS = 300_000
    const val REMINDER_CUE_GAP_SECONDS = 0.8

    /** Whether a phase's breathing cue fires at [beatIndex]. Hold/none never fire. */
    fun breathingCueShouldFire(enabled: Boolean, cue: BreathingCue, beatIndex: Int): Boolean =
        enabled && beatIndex == 0 && cue != BreathingCue.HOLD && cue != BreathingCue.NONE

    fun startSequence(
        reminderPresent: Boolean,
        countdownSeconds: Int,
        transitionMs: Int,
        isPreview: Boolean,
    ): List<StartStage> {
        if (isPreview) return emptyList()
        val s = mutableListOf<StartStage>()
        if (reminderPresent) s.add(StartStage.Reminder)
        if (countdownSeconds > 0) {
            if (reminderPresent) s.add(StartStage.Transition(TransitionType.AFTER_REMINDER, transitionMs))
            s.add(StartStage.Countdown(countdownSeconds))
        }
        s.add(StartStage.Transition(TransitionType.BEFORE_WORKOUT, transitionMs))
        return s
    }

    fun phaseDurationMs(beatIntervalMs: Int, beatCount: Int): Int = beatIntervalMs * beatCount

    /** start + k*interval for every beat k in 0 until [beats] (saturating). */
    fun beatDeadlines(startNs: Long, intervalNs: Long, beats: Int): List<Long> {
        if (beats <= 0) return emptyList()
        return (0 until beats).map { plus(startNs, times(it.toLong(), intervalNs)) }
    }

    /** Signed delta a - b in ns; never overflows (saturates at +-Long.MAX_VALUE). */
    fun deltaNs(a: Long, b: Long): Long {
        if (a >= b) {
            val d = a - b
            return if (d < 0) Long.MAX_VALUE else d // wrapped negative = overflow
        }
        val d = b - a
        return if (d < 0) -Long.MAX_VALUE else -d
    }

    /** Saturating clock-time addition for non-negative operands. */
    private fun plus(a: Long, b: Long): Long {
        val v = a + b
        return if (v < a && b >= 0) Long.MAX_VALUE else v
    }

    private fun times(a: Long, b: Long): Long {
        return try {
            Math.multiplyExact(a, b)
        } catch (e: ArithmeticException) {
            Long.MAX_VALUE
        }
    }

    /** min(nextBeatDeadline, endNs, lastHeartbeatNs + 1 s) on the given cursor. */
    fun nextDeadline(segment: Segment, cursor: ClockCursor): Long {
        var next = minOf(segment.endNs, plus(cursor.lastHeartbeatNs, HEARTBEAT_NS))
        if (segment.beats > 0 && cursor.lastBeatFired + 1 < segment.beats) {
            val offset = times((cursor.lastBeatFired + 1).toLong(), segment.intervalNs)
            next = minOf(next, plus(segment.startNs, offset))
        }
        return next
    }

    /**
     * Pure. The single event to deliver now, the cursor after applying it, and the next deadline.
     * Precedence: stale token, early, end, beat, heartbeat, none.
     */
    fun due(nowNs: Long, segment: Segment, currentToken: Long, cursor: ClockCursor): DueResult {
        if (segment.token != currentToken) return DueResult(DueEvent.None, cursor, null)
        val elapsed = deltaNs(nowNs, segment.startNs)
        if (elapsed < 0) return DueResult(DueEvent.None, cursor, nextDeadline(segment, cursor))
        if (nowNs >= segment.endNs) {
            return DueResult(DueEvent.SegmentEnd(segment.endNs), cursor, null)
        }
        var updated = cursor
        if (segment.beats > 0 && segment.intervalNs > 0) {
            val floorIndex = elapsed / segment.intervalNs
            val k = minOf(floorIndex, (segment.beats - 1).toLong()).toInt()
            if (k > cursor.lastBeatFired) {
                updated = updated.copy(lastBeatFired = k)
                return DueResult(DueEvent.Beat(k), updated, nextDeadline(segment, updated))
            }
        }
        if (nowNs >= plus(cursor.lastHeartbeatNs, HEARTBEAT_NS)) {
            updated = updated.copy(lastHeartbeatNs = nowNs)
            return DueResult(DueEvent.Heartbeat, updated, nextDeadline(segment, updated))
        }
        return DueResult(DueEvent.None, cursor, nextDeadline(segment, cursor))
    }

    /** The scheduled end when deltaNs(now, end) <= threshold (including now < end), else re-anchor at now. */
    fun nextAnchor(scheduledEndNs: Long, nowNs: Long): Anchor =
        if (deltaNs(nowNs, scheduledEndNs) <= REANCHOR_THRESHOLD_NS) {
            Anchor(scheduledEndNs, false)
        } else {
            Anchor(nowNs, true)
        }

    /** 0-based beat index containing [elapsedNs]; 0 when beats == 0 or intervalNs <= 0. */
    fun beatIndex(elapsedNs: Long, intervalNs: Long, beats: Int): Int {
        if (beats <= 0 || intervalNs <= 0) return 0
        return minOf(elapsedNs / intervalNs, (beats - 1).toLong()).toInt()
    }

    // MARK: reminder callbacks / watchdog

    /** A callback is honoured only if captured for the current generation AND segment, in the reminder stage. */
    fun acceptsReminderCallback(ticket: StageTicket, current: StageTicket, inReminder: Boolean): Boolean =
        ticket == current && inReminder

    /** True when more than the stall timeout passed since the last speech activity. */
    fun reminderStalled(lastActivityNs: Long, nowNs: Long): Boolean =
        deltaNs(nowNs, lastActivityNs) > REMINDER_STALL_TIMEOUT_NS

    // MARK: validatePlan

    /** Validates the INNER plan map (the engine unwraps arguments["plan"]). */
    fun validatePlan(map: Map<String, Any?>): PlanResult {
        return try {
            val intervalSeconds = number(map, "beatIntervalSeconds")
                ?: throw PlanRejection(PlanRejection.Kind.MISSING, "beatIntervalSeconds")
            if (!intervalSeconds.isFinite() || intervalSeconds <= 0) {
                throw PlanRejection(PlanRejection.Kind.INVALID, "beatIntervalSeconds")
            }
            val beatIntervalMs = roundHalfAway(minOf(5.0, maxOf(0.2, intervalSeconds)) * 1000).toInt()

            val rawPhasesValue = present(map["phases"])
                ?: throw PlanRejection(PlanRejection.Kind.MISSING, "phases")
            val rawPhases = rawPhasesValue as? List<*>
                ?: throw PlanRejection(PlanRejection.Kind.INVALID, "phases")
            if (rawPhases.isEmpty()) throw PlanRejection(PlanRejection.Kind.MISSING, "phases")
            val phases = mutableListOf<WorkoutPhase>()
            for (rawPhase in rawPhases) {
                val raw = stringKeyed(rawPhase) ?: throw PlanRejection(PlanRejection.Kind.INVALID, "phases")
                val typeRaw = string(raw, "type") ?: throw PlanRejection(PlanRejection.Kind.MISSING, "type")
                val type = PhaseType.fromWire(typeRaw)
                    ?: throw PlanRejection(PlanRejection.Kind.INVALID, "type")
                val cueRaw = string(raw, "breathingCue")
                    ?: throw PlanRejection(PlanRejection.Kind.MISSING, "breathingCue")
                val cue = BreathingCue.fromWire(cueRaw)
                    ?: throw PlanRejection(PlanRejection.Kind.INVALID, "breathingCue")
                val beats = integral(raw, "beatCount")
                    ?: throw PlanRejection(PlanRejection.Kind.MISSING, "beatCount")
                if (beats < 1) throw PlanRejection(PlanRejection.Kind.INVALID, "beatCount")
                phases.add(
                    WorkoutPhase(
                        id = string(raw, "id") ?: "",
                        type = type,
                        displayName = string(raw, "displayName") ?: "",
                        beatCount = minOf(16.0, beats).toInt(),
                        breathingCue = cue,
                        metronomeTickSource = string(raw, "metronomeTickSource") ?: "",
                        completesRep = bool(raw, "completesRep") ?: false,
                    ),
                )
            }

            val countdown = integral(map, "countdownSeconds") ?: 0.0
            if (countdown < 0) throw PlanRejection(PlanRejection.Kind.INVALID, "countdownSeconds")

            val transitionSeconds = number(map, "transitionIntervalSeconds") ?: 1.0
            if (!transitionSeconds.isFinite() || transitionSeconds <= 0) {
                throw PlanRejection(PlanRejection.Kind.INVALID, "transitionIntervalSeconds")
            }
            val transitionMs = roundHalfAway(minOf(3.0, maxOf(0.2, transitionSeconds)) * 1000).toInt()

            val reminderMessages = messages(map, "reminderMessages")

            PlanResult.Success(
                DecodedPlan(
                    beatIntervalMs = beatIntervalMs,
                    countdownSeconds = minOf(60.0, countdown).toInt(),
                    transitionMs = transitionMs,
                    phases = phases,
                    breathingCueEnabled = bool(map, "breathingCueEnabled") ?: true,
                    reminderEnabled = bool(map, "reminderEnabled") ?: false,
                    reminderMessages = reminderMessages,
                    isPreview = bool(map, "isPreview") ?: false,
                ),
            )
        } catch (rejection: PlanRejection) {
            PlanResult.Failure(rejection)
        } catch (e: RuntimeException) {
            PlanResult.Failure(PlanRejection(PlanRejection.Kind.INVALID, "plan"))
        }
    }

    /** null for a missing key or an explicit null. */
    private fun present(value: Any?): Any? = value

    @Suppress("UNCHECKED_CAST")
    private fun stringKeyed(value: Any?): Map<String, Any?>? {
        val m = value as? Map<*, *> ?: return null
        if (m.keys.any { it !is String }) return null
        return m as Map<String, Any?>
    }

    /** A non-Boolean Number as Double; null when missing; throws INVALID otherwise (Bool is not a number). */
    private fun number(map: Map<String, Any?>, key: String): Double? {
        val value = present(map[key]) ?: return null
        if (value is Boolean || value !is Number) throw PlanRejection(PlanRejection.Kind.INVALID, key)
        return value.toDouble()
    }

    /** Like [number] but requires a finite integral value (kept as Double so clamping precedes Int conversion). */
    private fun integral(map: Map<String, Any?>, key: String): Double? {
        val d = number(map, key) ?: return null
        if (!d.isFinite() || d != roundHalfAway(d)) throw PlanRejection(PlanRejection.Kind.INVALID, key)
        return d
    }

    private fun string(map: Map<String, Any?>, key: String): String? {
        val value = present(map[key]) ?: return null
        return value as? String ?: throw PlanRejection(PlanRejection.Kind.INVALID, key)
    }

    private fun bool(map: Map<String, Any?>, key: String): Boolean? {
        val value = present(map[key]) ?: return null
        return value as? Boolean ?: throw PlanRejection(PlanRejection.Kind.INVALID, key)
    }

    /**
     * Reminder messages, in order: missing/null -> empty; non-list or non-String element -> invalid;
     * elements trimmed and blanks dropped; more than [REMINDER_MAX_MESSAGES], or any message longer than
     * [REMINDER_MAX_MESSAGE_CHARS] characters (grapheme clusters, like Swift's Character) -> invalid.
     * Rejected, never truncated.
     */
    private fun messages(map: Map<String, Any?>, key: String): List<String> {
        val value = present(map[key]) ?: return emptyList()
        val raw = value as? List<*> ?: throw PlanRejection(PlanRejection.Kind.INVALID, key)
        val out = mutableListOf<String>()
        for (element in raw) {
            val text = element as? String ?: throw PlanRejection(PlanRejection.Kind.INVALID, key)
            val trimmed = trimWhitespaceAndNewlines(text)
            if (trimmed.isNotEmpty()) out.add(trimmed)
        }
        if (out.size > REMINDER_MAX_MESSAGES) throw PlanRejection(PlanRejection.Kind.INVALID, key)
        if (!out.all { characterCount(it) <= REMINDER_MAX_MESSAGE_CHARS }) {
            throw PlanRejection(PlanRejection.Kind.INVALID, key)
        }
        return out
    }

    // MARK: validatedSettings

    /** Clamp-only settings validation. Unknown keys are dropped; the result has exactly the Dart contract keys. */
    fun validatedSettings(values: Map<String, Any?>): Map<String, Any> {
        fun num(raw: Any?): Double? {
            if (raw is Boolean || raw !is Number) return null
            val d = raw.toDouble()
            return if (d.isFinite()) d else null
        }
        // Beat interval: tenths 5..20 (0.5-2.0 s), default/NaN -> 1.0. Pre-clamped so huge values stay safe.
        val intervalSeconds = num(values["beatIntervalSeconds"]) ?: 1.0
        val tenths = minOf(20.0, maxOf(5.0, roundHalfAway(minOf(100.0, maxOf(-100.0, intervalSeconds)) * 10)))
        val countdown = num(values["countdownSeconds"])?.let { minOf(15.0, maxOf(0.0, roundHalfAway(it))) } ?: 5.0
        val cadence = num(values["runningCadence"])?.let { minOf(220.0, maxOf(100.0, roundHalfAway(it))) } ?: 170.0

        // phaseBeatCounts: opaque keys (non-empty, <= 64 chars, <= 32 entries); values two (legacy) or three
        // numbers each clamped 1..5; anything else dropped. The Dart decoder adds the prep default of 2.
        val beatCounts = linkedMapOf<String, List<Int>>()
        val raw = values["phaseBeatCounts"] as? Map<*, *>
        if (raw != null) {
            for (key in raw.keys.filterIsInstance<String>().sorted()) {
                if (key.isEmpty() || characterCount(key) > 64) continue
                if (beatCounts.size >= 32) break
                val pair = raw[key] as? List<*> ?: continue
                if (pair.size != 2 && pair.size != 3) continue
                val beats = pair.mapNotNull { num(it) }.map { minOf(5.0, maxOf(1.0, roundHalfAway(it))).toInt() }
                if (beats.size == pair.size) beatCounts[key] = beats
            }
        }
        return mapOf(
            "exerciseId" to (values["exerciseId"] as? String ?: ""),
            "beatIntervalSeconds" to tenths / 10.0,
            "phaseBeatCounts" to beatCounts,
            "countdownSeconds" to countdown.toInt(),
            "reminderEnabled" to (values["reminderEnabled"] as? Boolean ?: false),
            "breathingCueEnabled" to (values["breathingCueEnabled"] as? Boolean ?: true),
            "runningCadence" to cadence.toInt(),
        )
    }

    // MARK: helpers

    /** Swift `Double.rounded()`: half away from zero. */
    fun roundHalfAway(d: Double): Double {
        if (!d.isFinite()) return d
        val t = if (d < 0) Math.ceil(d) else Math.floor(d)
        return if (Math.abs(d - t) >= 0.5) t + Math.signum(d) else t
    }

    /** Number of user-perceived characters (grapheme clusters), matching Swift's `String.count`. */
    fun characterCount(s: String): Int {
        if (s.isEmpty()) return 0
        val it = BreakIterator.getCharacterInstance()
        it.setText(s)
        var count = 0
        while (it.next() != BreakIterator.DONE) count++
        return count
    }

    private fun trimWhitespaceAndNewlines(s: String): String {
        var start = 0
        var end = s.length
        while (start < end && isTrimmable(s.codePointAt(start))) start += Character.charCount(s.codePointAt(start))
        while (end > start && isTrimmable(s.codePointBefore(end))) end -= Character.charCount(s.codePointBefore(end))
        return s.substring(start, end)
    }

    private fun isTrimmable(cp: Int): Boolean =
        Character.isWhitespace(cp) || Character.isSpaceChar(cp) || cp == 0x85
}
