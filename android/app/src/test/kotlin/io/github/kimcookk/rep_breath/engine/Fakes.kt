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
