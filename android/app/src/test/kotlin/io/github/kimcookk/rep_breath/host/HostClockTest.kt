package io.github.kimcookk.rep_breath.host

import org.junit.Assert.assertEquals
import org.junit.Test

class HostClockTest {
    @Test fun pastDeadlineRunsNow() {
        assertEquals(1000L, HostClock.uptimeFor(atNs = 5, nowNs = 10, uptimeNow = 1000))
        assertEquals(1000L, HostClock.uptimeFor(atNs = 10, nowNs = 10, uptimeNow = 1000))
    }

    @Test fun roundsUpToNextMillisecond() {
        assertEquals(1001L, HostClock.uptimeFor(atNs = 1, nowNs = 0, uptimeNow = 1000))
        assertEquals(1001L, HostClock.uptimeFor(atNs = 1_000_000, nowNs = 0, uptimeNow = 1000))
        assertEquals(1002L, HostClock.uptimeFor(atNs = 1_000_001, nowNs = 0, uptimeNow = 1000))
    }

    @Test fun oneSecondAhead() {
        assertEquals(2000L, HostClock.uptimeFor(atNs = 5_000_000_000L + 1_000_000_000L, nowNs = 5_000_000_000L, uptimeNow = 1000))
    }
}
