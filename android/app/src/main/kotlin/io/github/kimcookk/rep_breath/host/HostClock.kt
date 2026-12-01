package io.github.kimcookk.rep_breath.host

import android.os.Handler
import android.os.SystemClock
import io.github.kimcookk.rep_breath.engine.Cancellable
import io.github.kimcookk.rep_breath.engine.Clock
import io.github.kimcookk.rep_breath.engine.Scheduler
import io.github.kimcookk.rep_breath.engine.TickPlayer

/**
 * Monotonic clock plus a one-shot scheduler on the engine thread's [Handler]. The deadline is the engine's
 * System.nanoTime() value; it is converted to a SystemClock.uptimeMillis() target for `postAtTime` (rounded
 * UP so a timer never fires early, then the engine's `due()` decides what is due).
 */
class HostClock(private val handler: Handler) : Clock, Scheduler {
    /** Deadline of the timer task that is running right now (valid inside the task), for debug logs. */
    @Volatile var currentSchedNs: Long = 0L
        private set

    override fun nowNs(): Long = System.nanoTime()
    override fun epochMs(): Long = System.currentTimeMillis()

    override fun schedule(atNs: Long, task: Runnable): Cancellable {
        val token = Any()
        val at = uptimeFor(atNs, System.nanoTime(), SystemClock.uptimeMillis())
        handler.postAtTime({
            val fire = System.nanoTime()
            currentSchedNs = atNs
            RepLog.d { "timer sched_ns=$atNs fire_ns=$fire late_us=${(fire - atNs) / 1000}" }
            task.run()
        }, token, at)
        return object : Cancellable {
            override fun cancel() = handler.removeCallbacksAndMessages(token)
        }
    }

    companion object {
        /** Pure: uptime-millis target for a nanoTime deadline; rounds up, never earlier than [uptimeNow]. */
        fun uptimeFor(atNs: Long, nowNs: Long, uptimeNow: Long): Long {
            val deltaNs = atNs - nowNs
            if (deltaNs <= 0) return uptimeNow
            return uptimeNow + (deltaNs + 999_999L) / 1_000_000L
        }
    }
}

/** Logs every tick with the scheduled deadline next to the actual fire time (jitter source). */
class LoggingTickPlayer(private val delegate: TickPlayer, private val clock: HostClock) : TickPlayer {
    override fun tick(source: String) {
        if (SoundKeyMap.tickName(source) == null) {
            RepLog.d { "tick-silent src='$source'" }
            return
        }
        val sched = clock.currentSchedNs
        val fire = System.nanoTime()
        RepLog.d { if (sched == 0L) "tick src=$source fire_ns=$fire (first tick, no schedule)" else "tick src=$source sched_ns=$sched fire_ns=$fire late_us=${(fire - sched) / 1000}" }
        delegate.tick(source)
    }

    override fun stopAll() = delegate.stopAll()
}
