package io.github.kimcookk.rep_breath.host

import io.github.kimcookk.rep_breath.host.TtsErrorPolicy.Decision
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TtsErrorPolicyTest {
    @Test fun nonLastCueErrorIsSkippedAsProgress() {
        assertEquals(Decision.SKIP_PROGRESS, TtsErrorPolicy.decideReminderCue(false, -3))
        assertEquals(Decision.SKIP_PROGRESS, TtsErrorPolicy.decideReminderCue(false, -1))
    }

    @Test fun lastCueErrorFinishesTheStage() {
        assertEquals(Decision.SKIP_FINISH, TtsErrorPolicy.decideReminderCue(true, -3))
        assertEquals(Decision.SKIP_FINISH, TtsErrorPolicy.decideReminderCue(true, -5))
    }

    @Test fun serviceErrorIsFatalForAnyUtterance() {
        assertEquals(Decision.FATAL, TtsErrorPolicy.decideReminderCue(false, -4))
        assertEquals(Decision.FATAL, TtsErrorPolicy.decideReminderCue(true, -4))
        assertEquals(Decision.FATAL, TtsErrorPolicy.decideOther(-4))
    }

    @Test fun otherUtteranceErrorsAreIgnored() {
        assertEquals(Decision.IGNORE, TtsErrorPolicy.decideOther(-3))
        assertEquals(Decision.IGNORE, TtsErrorPolicy.decideOther(-1))
    }

    @Test fun fatalMessageIsTheIosString() {
        assertEquals("오디오 연결이 초기화됐어요. 다시 시작해주세요.", TtsErrorPolicy.ENGINE_RESET_MESSAGE)
    }

    @Test fun koreanAvailability() {
        assertTrue(TtsErrorPolicy.isKoreanAvailable(0))
        assertTrue(TtsErrorPolicy.isKoreanAvailable(1))
        assertTrue(TtsErrorPolicy.isKoreanAvailable(2))
        assertFalse(TtsErrorPolicy.isKoreanAvailable(-1))
        assertFalse(TtsErrorPolicy.isKoreanAvailable(-2))
    }

    @Test fun generationGuard() {
        assertTrue(TtsErrorPolicy.acceptsCallback(3, 3))
        assertFalse(TtsErrorPolicy.acceptsCallback(2, 3))
    }
    @Test fun generationIsParsedFromReminderAndGapIds() {
        assertEquals(7L, TtsErrorPolicy.generationOf("rem-7-2"))
        assertEquals(12L, TtsErrorPolicy.generationOf("gap-12-1"))
        assertEquals(5L, TtsErrorPolicy.generationOf("cd-5-3"))
        assertEquals(9L, TtsErrorPolicy.generationOf("rc-9-14"))
        assertEquals(null, TtsErrorPolicy.generationOf("other-1-1"))
        assertEquals(null, TtsErrorPolicy.generationOf("rem-x-1"))
    }
}
