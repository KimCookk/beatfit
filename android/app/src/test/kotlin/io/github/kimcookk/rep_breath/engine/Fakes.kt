package io.github.kimcookk.rep_breath.engine

/** Virtual time: [advanceMs] runs due scheduled tasks in deadline order, moving the clock to each deadline. */
class FakeClock(var ns: Long = 100_000_000_000L, var epoch: Long = 1_700_000_000_000L) : Clock {
    override fun nowNs(): Long = ns
    override fun epochMs(): Long = epoch
}

class FakeScheduler(private val clock: FakeClock) : Scheduler {
    private class Entry(val atNs: Long, val seq: Int, val task: Runnable) : Cancellable {
        var cancelled = false
        override fun cancel() { cancelled = true }
    }

    private val queue = mutableListOf<Entry>()
    private var seq = 0
    val pendingCount: Int get() = queue.count { !it.cancelled }
    val nextDeadlineNs: Long? get() = queue.filter { !it.cancelled }.minByOrNull { it.atNs }?.atNs

    override fun schedule(atNs: Long, task: Runnable): Cancellable {
        val e = Entry(atNs, seq++, task)
        queue.add(e)
        return e
    }

    /** Advance virtual time by [ms], firing every task due on the way. */
    fun advanceMs(ms: Long) = advanceNs(ms * 1_000_000)

    fun advanceNs(delta: Long) {
        val target = clock.ns + delta
        while (true) {
            val next = queue.filter { !it.cancelled && it.atNs <= target }.minWithOrNull(compareBy({ it.atNs }, { it.seq })) ?: break
            queue.remove(next)
            moveTo(next.atNs)
            next.task.run()
        }
        moveTo(target)
    }

    private fun moveTo(ns: Long) {
        if (ns <= clock.ns) return
        clock.epoch += (ns - clock.ns) / 1_000_000
        clock.ns = ns
    }

    /** Fire due tasks at the current time without advancing. */
    fun runDue() = advanceNs(0)
}

class FakeTickPlayer(private val clock: Clock) : TickPlayer {
    /** Every call the engine made, including empty sources (a real player no-ops on those). */
    val calls = mutableListOf<Pair<Long, String>>()

    /** Only the ticks a real player would actually sound. */
    val played: List<Pair<Long, String>> get() = calls.filter { it.second.isNotEmpty() }
    var stopCount = 0
    override fun tick(source: String) { calls.add(clock.nowNs() to source) }
    override fun stopAll() { stopCount++ }
}

class FakeCuePlayer(private val clock: Clock) : CuePlayer {
    val fired = mutableListOf<Pair<Long, BreathingCue>>()
    var stopCount = 0
    override fun fire(cue: BreathingCue) { fired.add(clock.nowNs() to cue) }
    override fun stopAll() { stopCount++ }
}

/**
 * Fake voice. [flushClearsTracking] = false simulates a late TTS callback racing a flush: the speaker keeps
 * its callbacks after stop, so only the engine's own ticket guard can reject them.
 */
class FakeVoice(var hasVoice: Boolean = true, private val flushClearsTracking: Boolean = true) : Voice {
    val output = FakeSpeechOutput()
    override val reminder = ReminderSpeaker(output)
    override val hasKoreanVoice: Boolean get() = hasVoice
    val countdown = mutableListOf<Int>()
    val reps = mutableListOf<Int>()
    var stopSpeakingCount = 0
    override fun speakCountdownNumber(n: Int) { countdown.add(n) }
    override fun speakRepCount(count: Int) { reps.add(count) }
    override fun stopSpeaking() {
        stopSpeakingCount++
        if (flushClearsTracking) reminder.stop()
    }
}

class RecordingEmitter : Emitter {
    val snapshots = mutableListOf<Map<String, Any?>>()
    override fun emit(snapshot: Map<String, Any?>) { snapshots.add(snapshot) }
    val states: List<String> get() = snapshots.map { it["state"] as String }
    val last: Map<String, Any?> get() = snapshots.last()
}
