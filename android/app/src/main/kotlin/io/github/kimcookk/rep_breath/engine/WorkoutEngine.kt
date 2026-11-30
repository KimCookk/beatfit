package io.github.kimcookk.rep_breath.engine

/** SessionState wire names (the Dart `SessionState.name`). */
enum class SessionState(val wire: String) {
    IDLE("idle"),
    REMINDER("reminder"),
    TRANSITION("transition"),
    COUNTDOWN("countdown"),
    BREATHING_PREPARATION("breathingPreparation"),
    FIRST_PHASE("firstPhase"),
    SECOND_PHASE("secondPhase"),
    REP_COMPLETED("repCompleted"),
    PAUSED("paused"),
    STOPPED("stopped"),
    COMPLETED("completed"),
    ERROR("error"),
    UNSUPPORTED("unsupported"),
}

/**
 * Port of the iOS `WorkoutEngine` state machine (generic executor + single source of truth), without any
 * audio-session, keep-alive or now-playing code. It holds the decoded plan and owns every state transition;
 * it never looks at an exercise id. The segment clock is the time axis: a phase advances and a rep is
 * counted ONLY in [handlePhaseElapsed]. The only audio callback that may end a stage is the LAST reminder
 * utterance's completion, covered by a watchdog (stall 30 s / ceiling 300 s).
 *
 * Threading: every public entry point must be called on ONE engine thread, and [Scheduler] must run its
 * tasks on that same thread. Voice or audio callbacks that arrive elsewhere must be re-posted to it first.
 * [Emitter.emit] is called synchronously on that thread; the host forwards to the main thread.
 */
class WorkoutEngine(
    private val clock: Clock,
    scheduler: Scheduler,
    private val tickPlayer: TickPlayer,
    private val cuePlayer: CuePlayer,
    private val voice: Voice,
    private val emitter: Emitter,
) {
    companion object {
        const val PLAN_ERROR_MESSAGE = "운동 정보를 불러오지 못했어요. 다시 시작해주세요."
        const val NO_KOREAN_VOICE_MESSAGE = "기기 설정에서 한국어 음성 데이터를 확인해주세요."
        private const val SECOND_NS = 1_000_000_000L
        private const val MS_NS = 1_000_000L

        private fun isPhaseState(s: SessionState?) =
            s == SessionState.BREATHING_PREPARATION || s == SessionState.FIRST_PHASE || s == SessionState.SECOND_PHASE
    }

    private val phaseClock = PhaseClock(clock, scheduler) { event, seg -> handle(event, seg) }

    private var state = SessionState.IDLE
    private var repCount = 0
    private var isPreview = false
    private var message: String? = null

    private var plan: DecodedPlan? = null
    private var startStages: List<StartStage> = emptyList()
    private var stageIndex = 0

    private var currentPhaseIndex = 0
    private var currentBeat = 0 // 1-based, phase states only
    private var countdownTotal = 0
    private var countdownRemaining = 0
    private var transitionType: TransitionType? = null

    // Async-callback guards. Tokens start at 1 (the clock treats 0 as "not armed").
    private var generation = 0L
    private var segmentToken = 0L

    // Reminder stage. Monotonic ns, same base as the segment clock.
    private var reminderCueIndex = 0
    private var reminderLastActivityNs = 0L

    private var pausedFrom: SessionState? = null
    private var frozen: FrozenPosition? = null

    private val currentTicket: StageTicket get() = StageTicket(generation, segmentToken)

    private fun accepts(t: StageTicket) =
        SessionTimeline.acceptsReminderCallback(t, currentTicket, state == SessionState.REMINDER)

    // MARK: Control surface

    /** Decode {plan: <map>}, validate BEFORE anything starts, and begin the start stages. */
    fun start(arguments: Map<String, Any?>) {
        stopEverything(emitState = false)
        val planMap = stringKeyed(arguments["plan"])
        if (planMap == null) {
            fail(PLAN_ERROR_MESSAGE)
            return
        }
        val decoded = when (val r = SessionTimeline.validatePlan(planMap)) {
            is PlanResult.Success -> r.plan
            is PlanResult.Failure -> {
                fail(PLAN_ERROR_MESSAGE)
                return
            }
        }
        if (!voice.hasKoreanVoice) {
            fail(NO_KOREAN_VOICE_MESSAGE)
            return
        }

        plan = decoded
        isPreview = decoded.isPreview
        repCount = 0
        currentPhaseIndex = 0
        message = null

        generation += 1
        segmentToken += 1
        startStages = SessionTimeline.startSequence(
            reminderPresent = decoded.reminderEnabled && !decoded.isPreview && decoded.reminderMessages.isNotEmpty(),
            countdownSeconds = decoded.countdownSeconds,
            transitionMs = decoded.transitionMs,
            isPreview = decoded.isPreview,
        )
        stageIndex = 0
        val now = clock.nowNs()
        if (startStages.isEmpty()) enterPhase(0, now) else enterStage(0, now)
    }

    /** Re-emits the current snapshot (listener attach and `requestSnapshot`). Valid in every state. */
    fun emitCurrentSnapshot() {
        emit()
    }

    fun stop() {
        stopEverything(emitState = true)
    }

    fun fail(text: String) {
        stopEverything(emitState = false)
        state = SessionState.ERROR
        message = text
        emit()
    }

    fun pause() {
        when (state) {
            SessionState.REMINDER, SessionState.TRANSITION, SessionState.COUNTDOWN,
            SessionState.BREATHING_PREPARATION, SessionState.FIRST_PHASE, SessionState.SECOND_PHASE -> {}
            else -> return // no-op (idle / paused / stopped / completed / error / unsupported)
        }
        pausedFrom = state
        frozen = phaseClock.freeze()
        segmentToken += 1 // freeze() cancelled the clock
        val beatIndex = frozen?.beatIndex ?: 0
        when (state) {
            SessionState.COUNTDOWN -> countdownRemaining = maxOf(1, countdownTotal - beatIndex)
            SessionState.BREATHING_PREPARATION, SessionState.FIRST_PHASE, SessionState.SECOND_PHASE ->
                currentBeat = beatIndex + 1
            else -> {}
        }
        teardownAudio()
        generation += 1
        segmentToken += 1
        state = SessionState.PAUSED
        emit()
    }

    fun resume() {
        val from = pausedFrom
        val activePlan = plan
        if (state != SessionState.PAUSED || from == null || activePlan == null) return
        generation += 1
        segmentToken += 1
        val beatIndex = frozen?.beatIndex ?: 0
        pausedFrom = null
        frozen = null
        val now = clock.nowNs()

        when (from) {
            // Reminder replays from the first cue under a fresh watchdog; transition restarts a full gap.
            SessionState.REMINDER, SessionState.TRANSITION -> enterStage(stageIndex, now)
            SessionState.COUNTDOWN -> {
                val k = minOf(beatIndex, maxOf(0, countdownTotal - 1))
                val startNs = now - k * SECOND_NS
                state = SessionState.COUNTDOWN
                countdownRemaining = countdownTotal - k
                arm(startNs, SECOND_NS, countdownTotal, startNs + countdownTotal * SECOND_NS, lastBeatFired = k)
                emit()
                voice.speakCountdownNumber(countdownRemaining)
            }
            SessionState.BREATHING_PREPARATION, SessionState.FIRST_PHASE, SessionState.SECOND_PHASE -> {
                if (currentPhaseIndex !in activePlan.phases.indices) {
                    stop()
                    return
                }
                val phase = activePlan.phases[currentPhaseIndex]
                val k = minOf(beatIndex, maxOf(0, phase.beatCount - 1))
                val intervalNs = activePlan.beatIntervalMs * MS_NS
                val startNs = now - k * intervalNs
                state = runningState(currentPhaseIndex)
                currentBeat = k + 1
                arm(startNs, intervalNs, phase.beatCount, startNs + phase.beatCount * intervalNs, lastBeatFired = k)
                emit()
                // Resuming into beat 0 replays its cue (fire-and-forget); later beats have no cue.
                if (SessionTimeline.breathingCueShouldFire(activePlan.breathingCueEnabled, phase.breathingCue, k)) {
                    cuePlayer.fire(phase.breathingCue)
                }
                tickPlayer.tick(phase.metronomeTickSource) // that beat's tick
            }
            else -> stop()
        }
    }

    // MARK: Segment arming (the only armSegment form)

    private fun arm(startNs: Long, intervalNs: Long, beats: Int, endNs: Long, lastBeatFired: Int = 0) {
        segmentToken += 1
        phaseClock.armSegment(Segment(segmentToken, startNs, intervalNs, beats, endNs), lastBeatFired)
    }

    // MARK: Start stages: every entry is arm, emit, audio

    private fun enterStage(index: Int, anchorNs: Long) {
        val activePlan = plan ?: return
        if (index >= startStages.size) {
            enterPhase(0, anchorNs)
            return
        }
        stageIndex = index
        currentBeat = 0
        when (val stage = startStages[index]) {
            StartStage.Reminder -> {
                state = SessionState.REMINDER
                transitionType = null
                countdownRemaining = 0
                reminderCueIndex = 0
                reminderLastActivityNs = anchorNs
                // Constant ceiling, never derived from the text; completion is the last utterance finishing.
                val ceilNs = SessionTimeline.REMINDER_CEILING_MS * MS_NS
                arm(anchorNs, ceilNs, 0, anchorNs + ceilNs)
                val ticket = currentTicket // captured AFTER arming
                emit()
                voice.reminder.play(
                    activePlan.reminderMessages,
                    ReminderCallbacks(
                        cueStarted = { cue ->
                            if (accepts(ticket)) {
                                reminderLastActivityNs = clock.nowNs()
                                if (cue != reminderCueIndex) {
                                    reminderCueIndex = cue
                                    emit()
                                }
                            }
                        },
                        progressed = {
                            if (accepts(ticket)) reminderLastActivityNs = clock.nowNs()
                        },
                        finished = {
                            if (accepts(ticket)) reminderDidFinish()
                        },
                    ),
                )
            }
            is StartStage.Transition -> {
                state = SessionState.TRANSITION
                transitionType = stage.type
                countdownRemaining = 0
                val lenNs = stage.durationMs * MS_NS
                arm(anchorNs, lenNs, 0, anchorNs + lenNs)
                emit() // no audio in a transition
            }
            is StartStage.Countdown -> {
                state = SessionState.COUNTDOWN
                transitionType = null
                countdownTotal = stage.seconds
                countdownRemaining = stage.seconds
                arm(anchorNs, SECOND_NS, stage.seconds, anchorNs + stage.seconds * SECOND_NS)
                emit()
                voice.speakCountdownNumber(stage.seconds)
            }
        }
    }

    private fun advanceStage(anchorNs: Long) {
        enterStage(stageIndex + 1, anchorNs)
    }

    /** The last reminder utterance finished (guarded): drop the watchdog, continue at now. */
    private fun reminderDidFinish() {
        segmentToken += 1
        phaseClock.cancel()
        advanceStage(clock.nowNs())
    }

    /** Lost-callback safety net: speech stalled or the constant ceiling was reached. Never fatal. */
    private fun reminderWatchdogFired() {
        voice.stopSpeaking()
        segmentToken += 1
        phaseClock.cancel()
        advanceStage(clock.nowNs())
    }

    // MARK: Clock events

    private fun handle(event: DueEvent, seg: Long) {
        if (seg != segmentToken) return // stale segment / earlier generation
        when (event) {
            DueEvent.None -> {}
            DueEvent.Heartbeat -> {
                if (state == SessionState.REMINDER &&
                    SessionTimeline.reminderStalled(reminderLastActivityNs, clock.nowNs())
                ) {
                    reminderWatchdogFired()
                }
            }
            is DueEvent.Beat -> handleBeat(event.index)
            is DueEvent.SegmentEnd -> handleSegmentEnd(event.scheduledEndNs)
        }
    }

    private fun handleBeat(k: Int) {
        when (state) {
            SessionState.COUNTDOWN -> {
                countdownRemaining = countdownTotal - k
                emit()
                voice.speakCountdownNumber(countdownRemaining)
            }
            SessionState.BREATHING_PREPARATION, SessionState.FIRST_PHASE, SessionState.SECOND_PHASE -> {
                val activePlan = plan
                if (activePlan == null || currentPhaseIndex !in activePlan.phases.indices) return
                currentBeat = k + 1
                tickPlayer.tick(activePlan.phases[currentPhaseIndex].metronomeTickSource)
                emit()
            }
            else -> {}
        }
    }

    private fun handleSegmentEnd(scheduledEndNs: Long) {
        when (state) {
            // Ceiling reached before the last utterance finished: watchdog backstop.
            SessionState.REMINDER -> reminderWatchdogFired()
            SessionState.TRANSITION, SessionState.COUNTDOWN -> advanceStage(anchor(scheduledEndNs))
            SessionState.BREATHING_PREPARATION, SessionState.FIRST_PHASE, SessionState.SECOND_PHASE ->
                handlePhaseElapsed(scheduledEndNs)
            else -> {}
        }
    }

    /** Drift-free anchor: the scheduled end unless the thread is more than 250 ms late. */
    private fun anchor(scheduledEndNs: Long): Long =
        SessionTimeline.nextAnchor(scheduledEndNs, clock.nowNs()).anchorNs

    // MARK: Per-phase execution

    private fun enterPhase(index: Int, startNs: Long) {
        val activePlan = plan
        if (activePlan == null || index !in activePlan.phases.indices) {
            stop()
            return
        }
        val phase = activePlan.phases[index]
        currentPhaseIndex = index
        currentBeat = 1
        transitionType = null
        countdownRemaining = 0
        state = runningState(index)
        val intervalNs = activePlan.beatIntervalMs * MS_NS
        arm(startNs, intervalNs, phase.beatCount, startNs + phase.beatCount * intervalNs)
        emit()
        // Breathing cue: one-shot at phase entry; never part of time math.
        if (SessionTimeline.breathingCueShouldFire(activePlan.breathingCueEnabled, phase.breathingCue, 0)) {
            cuePlayer.fire(phase.breathingCue)
        }
        tickPlayer.tick(phase.metronomeTickSource) // beat 1 at t = 0
    }

    /**
     * In-phase running state derived from the phase's POSITION only. No exercise knowledge: a
     * breathingPreparation type maps to breathingPreparation, else the Nth non-prep phase maps to
     * first/second by order.
     */
    private fun runningState(index: Int): SessionState {
        val phases = plan?.phases
        if (phases == null || index !in phases.indices) return SessionState.FIRST_PHASE
        if (phases[index].type == PhaseType.BREATHING_PREPARATION) return SessionState.BREATHING_PREPARATION
        var nonPrepOrdinal = 0
        for (i in 0..index) if (phases[i].type != PhaseType.BREATHING_PREPARATION) nonPrepOrdinal += 1
        return if (nonPrepOrdinal <= 1) SessionState.FIRST_PHASE else SessionState.SECOND_PHASE
    }

    /** The ONLY place a phase advances or a rep is counted. */
    private fun handlePhaseElapsed(scheduledEndNs: Long) {
        val activePlan = plan
        if (activePlan == null || currentPhaseIndex !in activePlan.phases.indices) {
            stop()
            return
        }
        val next = anchor(scheduledEndNs)
        val finished = activePlan.phases[currentPhaseIndex]

        if (isPreview) {
            // Preview runs phases[0..n-1] exactly once; ignores completesRep; auto-stops on the last.
            val nextIndex = currentPhaseIndex + 1
            if (nextIndex >= activePlan.phases.size) stop() else enterPhase(nextIndex, next)
            return
        }

        if (finished.completesRep) {
            repCount += 1
            state = SessionState.REP_COMPLETED
            emit() // one snapshot, timing fields 0
            voice.speakRepCount(repCount)
        }
        enterPhase((currentPhaseIndex + 1) % activePlan.phases.size, next)
    }

    // MARK: Teardown

    /** Immediate, total teardown valid from ANY state. [emitState] is false during start's pre-clean. */
    private fun stopEverything(emitState: Boolean) {
        generation += 1
        segmentToken += 1
        phaseClock.cancel() // reminder watchdog, transition, countdown, phase clock
        teardownAudio()
        reminderCueIndex = 0
        reminderLastActivityNs = 0
        plan = null
        startStages = emptyList()
        stageIndex = 0
        transitionType = null
        countdownTotal = 0
        countdownRemaining = 0
        currentBeat = 0
        pausedFrom = null
        frozen = null
        if (emitState) {
            state = SessionState.STOPPED
            isPreview = false
            message = null
            emit()
        }
    }

    /** Metronome, cue and voice (reminder/countdown/rep) off. */
    private fun teardownAudio() {
        tickPlayer.stopAll()
        cuePlayer.stopAll()
        voice.stopSpeaking()
    }

    // MARK: Emit (the only producer of SessionSnapshot)

    private fun emit() {
        val values = linkedMapOf<String, Any?>(
            "state" to state.wire,
            "repCount" to repCount,
            "isPreview" to isPreview,
        )
        // The state whose position fields are reported (paused reports where it was paused).
        val position = if (state == SessionState.PAUSED) pausedFrom else state
        val inPhase = isPhaseState(state)
        val pausedInPhase = state == SessionState.PAUSED && isPhaseState(pausedFrom)

        var beat = 0
        var beatTotal = 0
        var durationMs = 0L
        var remainingMs = 0L
        var startedAtMs = 0L
        var endsAtMs = 0L

        val activePlan = plan
        if (activePlan != null) {
            values["beatIntervalMs"] = activePlan.beatIntervalMs
            val type = transitionType
            if (position == SessionState.TRANSITION && type != null) values["transitionType"] = type.wire
            if (position == SessionState.COUNTDOWN) values["countdownRemaining"] = countdownRemaining
            if (state == SessionState.REMINDER && reminderCueIndex in activePlan.reminderMessages.indices) {
                values["reminderCueIndex"] = reminderCueIndex
                values["reminderCueCount"] = activePlan.reminderMessages.size
                values["reminderCueText"] = activePlan.reminderMessages[reminderCueIndex]
            }
            val phaseContext = inPhase || pausedInPhase || position == SessionState.REP_COMPLETED
            if (phaseContext && currentPhaseIndex in activePlan.phases.indices) {
                val phase = activePlan.phases[currentPhaseIndex]
                values["currentPhaseId"] = phase.id
                values["currentPhaseLabel"] = phase.displayName
                values["currentPhaseType"] = phase.type.wire
                if (inPhase || pausedInPhase) {
                    beat = currentBeat
                    beatTotal = phase.beatCount
                    durationMs = SessionTimeline.phaseDurationMs(activePlan.beatIntervalMs, phase.beatCount).toLong()
                }
            }
            // Only phase states read the live clock; paused-in-phase uses the frozen remainder with epoch
            // fields 0; every other state reports 0.
            val pos = if (inPhase) phaseClock.position() else null
            if (pos != null) {
                val epochNowMs = clock.epochMs()
                val seg = pos.segment
                startedAtMs = epochNowMs + SessionTimeline.deltaNs(seg.startNs, pos.nowNs) / 1_000_000
                endsAtMs = epochNowMs + SessionTimeline.deltaNs(seg.endNs, pos.nowNs) / 1_000_000
                remainingMs = maxOf(0L, SessionTimeline.deltaNs(seg.endNs, pos.nowNs) / 1_000_000)
            } else if (pausedInPhase) {
                remainingMs = frozen?.remainingMs ?: 0L
            }
        }
        values["currentBeat"] = beat
        values["beatTotal"] = beatTotal
        values["phaseDurationMs"] = durationMs
        values["phaseRemainingMs"] = remainingMs
        values["phaseStartedAtMs"] = startedAtMs
        values["phaseEndsAtMs"] = endsAtMs
        message?.let { values["message"] = it }
        emitter.emit(values)
    }

    @Suppress("UNCHECKED_CAST")
    private fun stringKeyed(value: Any?): Map<String, Any?>? {
        val m = value as? Map<*, *> ?: return null
        if (m.keys.any { it !is String }) return null
        return m as Map<String, Any?>
    }
}
