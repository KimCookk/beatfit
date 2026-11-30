package io.github.kimcookk.rep_breath.host

import io.github.kimcookk.rep_breath.host.NotificationText.Action
import io.github.kimcookk.rep_breath.engine.SessionState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NotificationTextTest {
    @Test fun everySessionStateHasADefinedMapping() {
        for (s in SessionState.values()) {
            val text = NotificationText.of(s.wire, "올리기", 3)
            val actions = NotificationText.actionsFor(s.wire)
            when (s) {
                SessionState.IDLE, SessionState.STOPPED, SessionState.COMPLETED, SessionState.ERROR, SessionState.UNSUPPORTED -> {
                    assertEquals("${s.wire} text", "", text)
                    assertTrue("${s.wire} actions", actions.isEmpty())
                }
                SessionState.PAUSED -> assertEquals(listOf(Action.RESUME, Action.STOP), actions)
                else -> {
                    assertTrue("${s.wire} text not empty", text.isNotEmpty())
                    assertEquals(listOf(Action.PAUSE, Action.STOP), actions)
                }
            }
        }
    }

    @Test fun texts() {
        assertEquals("안내 중", NotificationText.of("reminder", "", 0))
        assertEquals("준비 중", NotificationText.of("transition", "", 0))
        assertEquals("준비 중", NotificationText.of("countdown", "", 0))
        assertEquals("운동 중 · 올리기", NotificationText.of("firstPhase", "올리기", 0))
        assertEquals("운동 중 · 내리기 · 2회", NotificationText.of("secondPhase", "내리기", 2))
        assertEquals("운동 중 · 준비 호흡", NotificationText.of("breathingPreparation", "준비 호흡", 0))
        assertEquals("운동 중", NotificationText.of("firstPhase", "", 0))
        assertEquals("3회 완료", NotificationText.of("repCompleted", "내리기", 3))
        assertEquals("일시정지", NotificationText.of("paused", "올리기", 0))
        assertEquals("일시정지 · 4회", NotificationText.of("paused", "올리기", 4))
    }

    @Test fun labelsAndActivity() {
        assertEquals("일시정지", NotificationText.label(Action.PAUSE))
        assertEquals("재개", NotificationText.label(Action.RESUME))
        assertEquals("정지", NotificationText.label(Action.STOP))
        assertTrue(NotificationText.isActive("countdown"))
        assertFalse(NotificationText.isActive("paused"))
        assertTrue(NotificationText.isPaused("paused"))
        assertEquals("비트핏", NotificationText.APP_NAME)
    }
}
