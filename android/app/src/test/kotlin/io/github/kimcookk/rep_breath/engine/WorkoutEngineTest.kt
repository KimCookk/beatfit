package io.github.kimcookk.rep_breath.engine

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** State machine tests with fakes only: virtual clock, fake audio, fake voice. No Android, no real timers. */
class WorkoutEngineTest {
    private val ms = 1_000_000L
    private lateinit var clock: FakeClock
    private lateinit var scheduler: FakeScheduler
    private lateinit var ticks: FakeTickPlayer
    private lateinit var cues: FakeCuePlayer
    private lateinit var voice: FakeVoice
    private lateinit var emitter: RecordingEmitter
    private lateinit var engine: WorkoutEngine

    @Before
    fun setUp() = build(FakeVoice())

    private fun build(v: FakeVoice) {
        clock = FakeClock()
        scheduler = FakeScheduler(clock)
        ticks = FakeTickPlayer(clock)
        cues = FakeCuePlayer(clock)
        voice = v
        emitter = RecordingEmitter()
        engine = WorkoutEngine(clock, scheduler, ticks, cues, voice, emitter)
    }

    private fun phase(id: String, type: String, beats: Int, cue: String, tick: String, rep: Boolean) = mapOf(
        "id" to id, "type" to type, "displayName" to "label-$id", "beatCount" to beats,
        "breathingCue" to cue, "metronomeTickSource" to tick, "completesRep" to rep,
    )

    private val twoPhases = listOf(
        phase("up", "active", 2, "inhale", "tick_active", false),
        phase("down", "returnMovement", 3, "exhale", "tick_return", true),
    )

    private fun plan(
        phases: List<Map<String, Any?>> = twoPhases,
        countdown: Int = 5,
        reminder: Boolean = true,
        messages: List<String> = listOf("a", "b"),
        preview: Boolean = false,
        cue: Boolean = true,
        intervalSeconds: Double = 1.0,
    ): Map<String, Any?> = mapOf(
        "plan" to mapOf(
            "beatIntervalSeconds" to intervalSeconds, "countdownSeconds" to countdown,
            "transitionIntervalSeconds" to 1.0, "breathingCueEnabled" to cue, "reminderEnabled" to reminder,
            "reminderMessages" to messages, "isPreview" to preview, "phases" to phases,
        ),
    )

    private fun distinctStates(): List<String> = emitter.states.fold(mutableListOf()) { acc, s ->
        if (acc.lastOrNull() != s) acc.add(s)
        acc
    }

    private fun finishReminder() {
        val h = voice.output.handles
        voice.reminder.didStart(h.first())
        h.dropLast(1).forEach { voice.reminder.didFinish(it) }
        voice.reminder.didFinish(h.last())
    }

    private fun long(key: String) = (emitter.last[key] as Number).toLong()

    // MARK: start flow

    @Test
    fun fullStartFlowReminderTransitionCountdownTransitionWorkout() {
        engine.start(plan())
        assertEquals("reminder", emitter.last["state"])
        assertEquals(0, emitter.last["reminderCueIndex"])
        assertEquals(2, emitter.last["reminderCueCount"])
        assertEquals("a", emitter.last["reminderCueText"])
        assertEquals(listOf("a", "b"), voice.output.enqueued)

        voice.reminder.didStart(voice.output.handles[0])
        voice.reminder.didFinish(voice.output.handles[0])
        voice.reminder.didStart(voice.output.handles[1])
        assertEquals(1, emitter.last["reminderCueIndex"])
        assertEquals("b", emitter.last["reminderCueText"])

        scheduler.advanceMs(2000) // speech duration is not time math
        assertEquals("reminder", emitter.last["state"])
        voice.reminder.didFinish(voice.output.handles[1])
        assertEquals("transition", emitter.last["state"])
        assertEquals("afterReminder", emitter.last["transitionType"])
        assertNull(emitter.last["reminderCueText"])

        scheduler.advanceMs(999)
        assertEquals("transition", emitter.last["state"])
        scheduler.advanceMs(1)
        assertEquals("countdown", emitter.last["state"])
        assertEquals(5, emitter.last["countdownRemaining"])
        assertEquals(listOf(5), voice.countdown)

        scheduler.advanceMs(4000)
        assertEquals(listOf(5, 4, 3, 2, 1), voice.countdown)
        assertEquals(1, emitter.last["countdownRemaining"])
        scheduler.advanceMs(1000)
        assertEquals("transition", emitter.last["state"])
        assertEquals("beforeWorkout", emitter.last["transitionType"])
        scheduler.advanceMs(1000)
        assertEquals("firstPhase", emitter.last["state"])
        assertEquals(listOf("reminder", "transition", "countdown", "transition", "firstPhase"), distinctStates())
    }

    @Test
    fun reminderOffSkipsReminderAndFirstTransition() {
        engine.start(plan(reminder = false))
        assertEquals("countdown", emitter.states.first())
        scheduler.advanceMs(5000)
        assertEquals("transition", emitter.last["state"])
        assertEquals("beforeWorkout", emitter.last["transitionType"])
        scheduler.advanceMs(1000)
        assertEquals(listOf("countdown", "transition", "firstPhase"), distinctStates())
        assertTrue(voice.output.enqueued.isEmpty())
    }

    @Test
    fun reminderEnabledWithNoMessagesBehavesAsOff() {
        engine.start(plan(messages = emptyList()))
        assertEquals("countdown", emitter.states.first())
    }

    @Test
    fun countdownZeroGoesReminderThenOneTransitionThenWorkout() {
        engine.start(plan(countdown = 0))
        finishReminder()
        assertEquals("transition", emitter.last["state"])
        assertEquals("beforeWorkout", emitter.last["transitionType"])
        scheduler.advanceMs(1000)
        assertEquals(listOf("reminder", "transition", "firstPhase"), distinctStates())
        assertTrue(voice.countdown.isEmpty())
    }

    @Test
    fun reminderOffAndCountdownZeroGoesTransitionThenWorkout() {
        engine.start(plan(reminder = false, countdown = 0))
        assertEquals("transition", emitter.states.first())
        scheduler.advanceMs(1000)
        assertEquals(listOf("transition", "firstPhase"), distinctStates())
    }

    @Test
    fun previewStartsInThePhaseAndAutoStopsAfterOnePass() {
        engine.start(plan(preview = true))
        assertEquals("firstPhase", emitter.states.first())
        assertEquals(true, emitter.last["isPreview"])
        assertTrue(voice.output.enqueued.isEmpty())
        scheduler.advanceMs(2000)
        assertEquals("secondPhase", emitter.last["state"])
        assertEquals(0, emitter.last["repCount"])
        scheduler.advanceMs(3000)
        assertEquals("stopped", emitter.last["state"])
        assertEquals(0, emitter.last["repCount"])
        assertEquals(false, emitter.last["isPreview"])
        assertEquals(0, scheduler.pendingCount)
        assertTrue(voice.reps.isEmpty())
    }

    // MARK: phases, rep counting, audio

    @Test
    fun phaseTicksOnEntryAndEveryBeatAndRepsCountAtCompletesRep() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(1000) // transition
        val workoutStart = clock.ns
        assertEquals(listOf("tick_active"), ticks.played.map { it.second })
        assertEquals(listOf(BreathingCue.INHALE), cues.fired.map { it.second })

        scheduler.advanceMs(1000)
        assertEquals(listOf("tick_active", "tick_active"), ticks.played.map { it.second })
        assertEquals(workoutStart + 1000 * ms, ticks.played.last().first)

        scheduler.advanceMs(1000) // phase 1 ends -> phase 2 starts
        assertEquals("secondPhase", emitter.last["state"])
        assertEquals("down", emitter.last["currentPhaseId"])
        assertEquals("returnMovement", emitter.last["currentPhaseType"])
        assertEquals(BreathingCue.EXHALE, cues.fired.last().second)
        assertTrue(voice.reps.isEmpty())

        scheduler.advanceMs(3000) // phase 2 ends -> rep 1, back to phase 0
        assertEquals(listOf(1), voice.reps)
        assertEquals(1, emitter.last["repCount"])
        assertEquals("firstPhase", emitter.last["state"])
        val repSnapshot = emitter.snapshots.first { it["state"] == "repCompleted" }
        assertEquals(0, repSnapshot["currentBeat"])
        assertEquals(0L, repSnapshot["phaseDurationMs"])
        assertEquals(0L, repSnapshot["phaseRemainingMs"])
        assertEquals(0L, repSnapshot["phaseStartedAtMs"])
        assertEquals("down", repSnapshot["currentPhaseId"])
        assertEquals(1, repSnapshot["repCount"])
    }

    @Test
    fun breathingCueDisabledOrHoldNeverFires() {
        engine.start(plan(reminder = false, countdown = 0, cue = false))
        scheduler.advanceMs(6000)
        assertTrue(cues.fired.isEmpty())

        build(FakeVoice())
        engine.start(plan(reminder = false, countdown = 0, phases = listOf(phase("h", "active", 1, "hold", "tick_active", true))))
        scheduler.advanceMs(3000)
        assertTrue(cues.fired.isEmpty())
    }

    @Test
    fun breathingPreparationWithEmptyTickSourceIsASilentNoOp() {
        val phases = listOf(
            phase("prep", "breathingPreparation", 2, "inhale", "", false),
            phase("down", "returnMovement", 1, "exhale", "tick_return", false),
            phase("up", "active", 1, "inhale", "tick_active", true),
        )
        engine.start(plan(reminder = false, countdown = 0, phases = phases))
        scheduler.advanceMs(1000)
        assertEquals("breathingPreparation", emitter.last["state"])
        assertEquals(listOf("" ), ticks.calls.map { it.second })
        assertTrue(ticks.played.isEmpty())
        scheduler.advanceMs(1000) // second prep beat, still silent
        assertEquals(listOf("", ""), ticks.calls.map { it.second })
        assertTrue(ticks.played.isEmpty())
        scheduler.advanceMs(1000)
        assertEquals("firstPhase", emitter.last["state"])
        assertEquals(listOf("tick_return"), ticks.played.map { it.second })
        scheduler.advanceMs(1000)
        assertEquals("secondPhase", emitter.last["state"])
        scheduler.advanceMs(1000)
        assertEquals(1, emitter.last["repCount"])
        assertEquals("breathingPreparation", emitter.last["state"])
    }

    @Test
    fun twentyRepsChainWithoutDriftAndCountOutLoud() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(1000)
        val start = clock.ns
        scheduler.advanceMs(20 * 5000)
        assertEquals(20, voice.reps.size)
        assertEquals((1..20).toList(), voice.reps)
        assertEquals(start + 20 * 5000 * ms, clock.ns)
        assertEquals(start + 20 * 5000 * ms, ticks.played.last { it.second == "tick_active" }.first)
    }

    @Test
    fun lateWakeUpWithinThresholdKeepsTheGridAndBeyondItReanchors() {
        val onePhaseEach = listOf(
            phase("a", "active", 1, "none", "t1", false), phase("b", "active", 1, "none", "t2", false),
            phase("c", "active", 1, "none", "t3", false),
        )
        for ((lateMs, anchoredAtScheduledEnd) in listOf(100L to true, 250L to true, 251L to false, 400L to false)) {
            build(FakeVoice())
            engine.start(plan(reminder = false, countdown = 0, preview = true, phases = onePhaseEach))
            clock.ns += (1000 + lateMs) * ms // the thread wakes up late for the end of phase a
            clock.epoch += 1000 + lateMs
            scheduler.runDue()
            assertEquals("late $lateMs", "t2", ticks.played.last().second)
            val startedAgoMs = clock.epoch - long("phaseStartedAtMs")
            assertEquals("late $lateMs", if (anchoredAtScheduledEnd) lateMs else 0L, startedAgoMs)
        }
    }

    // MARK: snapshot fields

    @Test
    fun phaseSnapshotCarriesTimingAndNonPhaseStatesCarryZeros() {
        engine.start(plan(reminder = false, countdown = 0))
        assertEquals(0L, long("phaseDurationMs"))
        assertEquals(0L, long("phaseStartedAtMs"))
        assertEquals(0L, long("phaseEndsAtMs"))
        scheduler.advanceMs(1000)
        assertEquals("firstPhase", emitter.last["state"])
        assertEquals(1000, emitter.last["beatIntervalMs"])
        assertEquals(1, emitter.last["currentBeat"])
        assertEquals(2, emitter.last["beatTotal"])
        assertEquals(2000L, long("phaseDurationMs"))
        assertEquals(2000L, long("phaseRemainingMs"))
        assertEquals(2000L, long("phaseEndsAtMs") - long("phaseStartedAtMs"))
        assertEquals(clock.epoch, long("phaseStartedAtMs"))
        assertEquals("up", emitter.last["currentPhaseId"])
        assertEquals("label-up", emitter.last["currentPhaseLabel"])
        assertEquals("active", emitter.last["currentPhaseType"])

        scheduler.advanceMs(1000)
        assertEquals(2, emitter.last["currentBeat"])
        engine.emitCurrentSnapshot()
        assertEquals(1000L, long("phaseRemainingMs"))
    }

    @Test
    fun everySnapshotUsesOnlyDartContractKeys() {
        val allowed = setOf(
            "state", "repCount", "currentPhaseId", "currentPhaseLabel", "currentPhaseType", "transitionType",
            "countdownRemaining", "currentBeat", "beatTotal", "beatIntervalMs", "phaseDurationMs", "phaseRemainingMs",
            "phaseStartedAtMs", "phaseEndsAtMs", "isPreview", "message", "reminderCueIndex", "reminderCueCount",
            "reminderCueText",
        )
        val always = setOf("state", "repCount", "isPreview", "currentBeat", "beatTotal", "phaseDurationMs",
            "phaseRemainingMs", "phaseStartedAtMs", "phaseEndsAtMs")
        engine.start(plan())
        finishReminder()
        scheduler.advanceMs(30_000)
        engine.pause()
        engine.resume()
        scheduler.advanceMs(10_000)
        engine.stop()
        engine.start(mapOf("plan" to "bad"))
        assertTrue(emitter.snapshots.size > 10)
        for (s in emitter.snapshots) {
            assertTrue("unexpected keys ${s.keys - allowed}", allowed.containsAll(s.keys))
            assertTrue("missing ${always - s.keys}", s.keys.containsAll(always))
        }
        val states = emitter.states.toSet()
        for (name in setOf("reminder", "transition", "countdown", "firstPhase", "secondPhase", "repCompleted", "paused", "stopped", "error")) {
            assertTrue("state $name was never emitted ($states)", name in states)
        }
    }

    @Test
    fun requestSnapshotAndListenerAttachReEmitInEveryState() {
        engine.emitCurrentSnapshot()
        assertEquals("idle", emitter.last["state"])
        assertEquals(0, emitter.last["repCount"])
        assertEquals(false, emitter.last["isPreview"])

        engine.start(plan())
        val n = emitter.snapshots.size
        engine.emitCurrentSnapshot()
        assertEquals(n + 1, emitter.snapshots.size)
        assertEquals("reminder", emitter.last["state"])
        assertEquals(emitter.snapshots[n - 1], emitter.last)

        engine.pause()
        engine.emitCurrentSnapshot()
        assertEquals("paused", emitter.last["state"])
        engine.stop()
        engine.emitCurrentSnapshot()
        assertEquals("stopped", emitter.last["state"])
    }

    // MARK: pause / resume

    @Test
    fun pauseInPhaseFreezesPositionAndResumeRestartsTheSameBeat() {
        engine.start(plan(reminder = false, countdown = 0, phases = listOf(phase("p", "active", 3, "inhale", "t", true))))
        scheduler.advanceMs(1000)
        scheduler.advanceMs(1400) // 400 ms into beat index 1 of 3
        val tickCountBefore = ticks.played.size
        engine.pause()
        assertEquals("paused", emitter.last["state"])
        assertEquals(2, emitter.last["currentBeat"])
        assertEquals(3, emitter.last["beatTotal"])
        assertEquals(3000L, long("phaseDurationMs"))
        assertEquals(1600L, long("phaseRemainingMs"))
        assertEquals(0L, long("phaseStartedAtMs"))
        assertEquals(0L, long("phaseEndsAtMs"))
        assertEquals("p", emitter.last["currentPhaseId"])
        assertEquals(0, scheduler.pendingCount)
        assertTrue(ticks.stopCount >= 1 && cues.stopCount >= 1)

        scheduler.advanceMs(60_000)
        assertEquals(tickCountBefore, ticks.played.size)
        engine.emitCurrentSnapshot()
        assertEquals(1600L, long("phaseRemainingMs"))

        val cueCount = cues.fired.size
        engine.resume()
        assertEquals("firstPhase", emitter.last["state"])
        assertEquals(2, emitter.last["currentBeat"])
        assertEquals(2000L, long("phaseRemainingMs")) // the beat restarts in full
        assertEquals(tickCountBefore + 1, ticks.played.size)
        assertEquals(cueCount, cues.fired.size) // beat 1 has no cue
        scheduler.advanceMs(2000)
        assertEquals(1, emitter.last["repCount"])
    }

    @Test
    fun resumeAtBeatZeroReplaysTheBreathingCue() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(1000)
        scheduler.advanceMs(300)
        assertEquals(1, cues.fired.size)
        engine.pause()
        assertEquals(1, emitter.last["currentBeat"])
        engine.resume()
        assertEquals(2, cues.fired.size)
        assertEquals(BreathingCue.INHALE, cues.fired.last().second)
        assertEquals(2000L, long("phaseRemainingMs"))
    }

    @Test
    fun pauseInCountdownResumesFromTheRemainingSecond() {
        engine.start(plan(reminder = false))
        scheduler.advanceMs(2500) // countdown shows 3 (5,4,3 spoken)
        assertEquals(3, emitter.last["countdownRemaining"])
        engine.pause()
        assertEquals("paused", emitter.last["state"])
        assertEquals(3, emitter.last["countdownRemaining"])
        scheduler.advanceMs(20_000)
        assertEquals(listOf(5, 4, 3), voice.countdown)
        engine.resume()
        assertEquals("countdown", emitter.last["state"])
        assertEquals(3, emitter.last["countdownRemaining"])
        assertEquals(listOf(5, 4, 3, 3), voice.countdown)
        scheduler.advanceMs(3000)
        assertEquals(listOf(5, 4, 3, 3, 2, 1), voice.countdown)
        assertEquals("transition", emitter.last["state"])
    }

    @Test
    fun pauseInReminderReplaysFromTheFirstCueOnResume() {
        engine.start(plan())
        voice.reminder.didStart(voice.output.handles[0])
        voice.reminder.didFinish(voice.output.handles[0])
        voice.reminder.didStart(voice.output.handles[1])
        assertEquals(1, emitter.last["reminderCueIndex"])
        engine.pause()
        assertEquals("paused", emitter.last["state"])
        assertNull(emitter.last["reminderCueText"])
        assertTrue(voice.stopSpeakingCount >= 2)
        engine.resume()
        assertEquals("reminder", emitter.last["state"])
        assertEquals(0, emitter.last["reminderCueIndex"])
        assertEquals(listOf("a", "b", "a", "b"), voice.output.enqueued)
        // The old utterance handles are dead; only the new ones complete the stage.
        voice.reminder.didFinish(voice.output.handles[1])
        assertEquals("reminder", emitter.last["state"])
        voice.reminder.didFinish(voice.output.handles[3])
        assertEquals("transition", emitter.last["state"])
    }

    @Test
    fun pauseInTransitionRestartsAFullTransition() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(900)
        engine.pause()
        assertEquals("paused", emitter.last["state"])
        assertEquals("beforeWorkout", emitter.last["transitionType"])
        scheduler.advanceMs(10_000)
        engine.resume()
        assertEquals("transition", emitter.last["state"])
        scheduler.advanceMs(999)
        assertEquals("transition", emitter.last["state"])
        scheduler.advanceMs(1)
        assertEquals("firstPhase", emitter.last["state"])
    }

    @Test
    fun pauseAndResumeAreNoOpsOutsideTheirStates() {
        engine.pause()
        engine.resume()
        assertTrue(emitter.snapshots.isEmpty())
        engine.start(plan(reminder = false))
        engine.resume() // not paused
        val n = emitter.snapshots.size
        engine.pause()
        engine.pause() // already paused
        assertEquals(n + 1, emitter.snapshots.size)
        engine.stop()
        val m = emitter.snapshots.size
        engine.pause()
        engine.resume()
        assertEquals(m, emitter.snapshots.size)
    }

    // MARK: stop

    @Test
    fun stopFromAnyStateTearsEverythingDown() {
        val starters: List<Pair<String, () -> Unit>> = listOf(
            "reminder" to { engine.start(plan()) },
            "transition" to { engine.start(plan(reminder = false, countdown = 0)) },
            "countdown" to { engine.start(plan(reminder = false)) },
            "firstPhase" to { engine.start(plan(reminder = false, countdown = 0)); scheduler.advanceMs(1500) },
            "secondPhase" to { engine.start(plan(reminder = false, countdown = 0)); scheduler.advanceMs(3500) },
            "paused" to { engine.start(plan(reminder = false, countdown = 0)); scheduler.advanceMs(1500); engine.pause() },
            "error" to { engine.start(mapOf("plan" to 3)) },
            "idle" to { },
        )
        for ((name, begin) in starters) {
            build(FakeVoice())
            begin()
            val ticksBefore = ticks.calls.size
            val stopsBefore = voice.stopSpeakingCount
            engine.stop()
            assertEquals(name, "stopped", emitter.last["state"])
            assertEquals(name, 0, scheduler.pendingCount)
            assertTrue(name, voice.stopSpeakingCount > stopsBefore)
            assertEquals(name, false, emitter.last["isPreview"])
            assertNull(name, emitter.last["message"])
            scheduler.advanceMs(120_000)
            assertEquals(name, ticksBefore, ticks.calls.size)
            assertEquals(name, "stopped", emitter.last["state"])
            assertTrue(name, voice.countdown.size <= 5)
        }
    }

    @Test
    fun stopThenRestartRunsACleanSession() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(2500)
        engine.stop()
        engine.start(plan(reminder = false, countdown = 2))
        assertEquals("countdown", emitter.last["state"])
        assertEquals(0, emitter.last["repCount"])
        assertTrue(scheduler.pendingCount > 0)
        scheduler.advanceMs(2000)
        assertEquals("transition", emitter.last["state"])
    }

    @Test
    fun startWhileRunningReplacesTheSession() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(1500)
        engine.start(plan(reminder = false, countdown = 3))
        assertEquals("countdown", emitter.last["state"])
        assertFalse(emitter.states.contains("stopped"))
        scheduler.advanceMs(3000)
        assertEquals("transition", emitter.last["state"])
    }

    // MARK: stale callbacks

    @Test
    fun lateReminderCallbackAfterStopIsDroppedByTheTicketGuard() {
        build(FakeVoice(flushClearsTracking = false))
        engine.start(plan())
        val last = voice.output.handles.last()
        engine.stop()
        val n = emitter.snapshots.size
        voice.reminder.didStart(voice.output.handles[0])
        voice.reminder.didFinish(last)
        assertEquals(n, emitter.snapshots.size)
        assertEquals("stopped", emitter.last["state"])
        assertEquals(0, scheduler.pendingCount)
    }

    @Test
    fun lateReminderCallbackFromAnEarlierSessionCannotAdvanceTheNewOne() {
        build(FakeVoice(flushClearsTracking = false))
        engine.start(plan())
        val oldHandles = voice.output.handles.toList()
        engine.start(plan())
        assertEquals("reminder", emitter.last["state"])
        // The speaker re-tracks the new handles; the old session's callbacks must not match anything.
        voice.reminder.didFinish(oldHandles.last())
        assertEquals("reminder", emitter.last["state"])
        voice.reminder.didFinish(voice.output.handles.last())
        assertEquals("transition", emitter.last["state"])
    }

    @Test
    fun staleClockEventsFromAReplacedSegmentAreIgnored() {
        engine.start(plan(reminder = false, countdown = 0))
        scheduler.advanceMs(1000)
        engine.pause()
        val n = emitter.snapshots.size
        scheduler.advanceMs(10_000)
        assertEquals(n, emitter.snapshots.size)
    }

    // MARK: watchdog

    @Test
    fun reminderStallWatchdogAdvancesAfterThirtySecondsWithoutProgress() {
        engine.start(plan())
        voice.reminder.didStart(voice.output.handles[0])
        scheduler.advanceMs(30_000)
        assertEquals("reminder", emitter.last["state"])
        scheduler.advanceMs(1_000)
        assertEquals("transition", emitter.last["state"])
        assertEquals("afterReminder", emitter.last["transitionType"])
        assertFalse(voice.reminder.isPlaying)
    }

    @Test
    fun reminderProgressKeepsTheWatchdogQuietUntilTheCeiling() {
        engine.start(plan())
        repeat(14) { // 280 s, with speech progress every 20 s
            scheduler.advanceMs(20_000)
            voice.reminder.didProgress(voice.output.handles[0])
            assertEquals("reminder", emitter.last["state"])
        }
        scheduler.advanceMs(20_000) // the 300 s ceiling
        assertEquals("transition", emitter.last["state"])
        assertEquals("afterReminder", emitter.last["transitionType"])
    }

    // MARK: rejection and errors

    @Test
    fun rejectedPlanBecomesAnErrorSnapshotAndStartsNothing() {
        engine.start(mapOf("plan" to mapOf("beatIntervalSeconds" to 0, "phases" to twoPhases)))
        assertEquals("error", emitter.last["state"])
        assertEquals(WorkoutEngine.PLAN_ERROR_MESSAGE, emitter.last["message"])
        assertEquals(0, scheduler.pendingCount)
        assertTrue(voice.output.enqueued.isEmpty())
        engine.start(emptyMap())
        assertEquals(WorkoutEngine.PLAN_ERROR_MESSAGE, emitter.last["message"])
    }

    @Test
    fun missingKoreanVoiceFailsBeforeAnythingStarts() {
        build(FakeVoice(hasVoice = false))
        engine.start(plan())
        assertEquals("error", emitter.last["state"])
        assertEquals(WorkoutEngine.NO_KOREAN_VOICE_MESSAGE, emitter.last["message"])
        assertEquals(0, scheduler.pendingCount)
        assertTrue(voice.output.enqueued.isEmpty())
    }

    @Test
    fun errorMessageClearsOnTheNextStart() {
        engine.start(emptyMap())
        engine.start(plan(reminder = false))
        assertNull(emitter.last["message"])
    }

    // MARK: no exercise ids

    @Test
    fun engineSourcesNeverMentionAnExerciseId() {
        val ids = listOf("chestPress", "latPulldown", "shoulderPress", "legPress", "legCurl", "bicepCurl", "squat", "running")
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "src/main/kotlin/io/github/kimcookk/rep_breath/engine").isDirectory) dir = dir.parentFile
        val sources = File(dir, "src/main/kotlin/io/github/kimcookk/rep_breath/engine").listFiles { f -> f.extension == "kt" }!!
        assertTrue(sources.isNotEmpty())
        for (f in sources) for (id in ids) assertFalse("${f.name} mentions $id", f.readText().contains("\"$id\""))
        val androidSources = File(dir, "src/main/kotlin/io/github/kimcookk/rep_breath").listFiles { f -> f.extension == "kt" }!!
        for (f in androidSources) for (id in ids) assertFalse("${f.name} mentions $id", f.readText().contains("\"$id\""))
    }

    @Test
    fun engineSourcesHaveNoAndroidImports() {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "src/main/kotlin/io/github/kimcookk/rep_breath/engine").isDirectory) dir = dir.parentFile
        val sources = File(dir, "src/main/kotlin/io/github/kimcookk/rep_breath/engine").listFiles { f -> f.extension == "kt" }!!
        for (f in sources) {
            val bad = f.readLines().filter { it.startsWith("import android.") || it.startsWith("import io.flutter") }
            assertTrue("${f.name} imports $bad", bad.isEmpty())
        }
    }
}
