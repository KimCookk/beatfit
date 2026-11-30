package io.github.kimcookk.rep_breath.host

import io.github.kimcookk.rep_breath.host.InterruptionPolicy.Action
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InterruptionPolicyTest {
    @Test fun lossAndTransientLossPause() {
        assertEquals(Action.PAUSE, InterruptionPolicy.onFocusChange(-1))
        assertEquals(Action.PAUSE, InterruptionPolicy.onFocusChange(-2))
    }

    @Test fun duckAndGainAreIgnored() {
        assertEquals(Action.IGNORE, InterruptionPolicy.onFocusChange(-3))
        assertEquals(Action.IGNORE, InterruptionPolicy.onFocusChange(1)) // never auto-resume
        assertEquals(Action.IGNORE, InterruptionPolicy.onFocusChange(2))
    }

    @Test fun noisyPauses() {
        assertEquals(Action.PAUSE, InterruptionPolicy.onNoisy())
    }

    @Test fun reRequestOnlyAfterPermanentLoss() {
        assertTrue(InterruptionPolicy.isPermanentLoss(-1))
        assertFalse(InterruptionPolicy.isPermanentLoss(-2))
        assertTrue(InterruptionPolicy.mustRequestBeforeResume(true))
        assertFalse(InterruptionPolicy.mustRequestBeforeResume(false))
    }
}
