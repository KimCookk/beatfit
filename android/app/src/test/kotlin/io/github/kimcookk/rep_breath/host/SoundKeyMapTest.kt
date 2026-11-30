package io.github.kimcookk.rep_breath.host

import io.github.kimcookk.rep_breath.engine.BreathingCue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SoundKeyMapTest {
    @Test fun knownTickSources() {
        assertEquals("tick_active", SoundKeyMap.tickName("tick_active"))
        assertEquals("tick_return", SoundKeyMap.tickName("tick_return"))
    }

    @Test fun emptyAndUnknownTickSourcesAreSilent() {
        assertNull(SoundKeyMap.tickName(""))
        assertNull(SoundKeyMap.tickName("nope"))
        assertNull(SoundKeyMap.tickName("inhale"))
    }

    @Test fun cues() {
        assertEquals("inhale", SoundKeyMap.cueName(BreathingCue.INHALE))
        assertEquals("exhale", SoundKeyMap.cueName(BreathingCue.EXHALE))
        assertNull(SoundKeyMap.cueName(BreathingCue.HOLD))
        assertNull(SoundKeyMap.cueName(BreathingCue.NONE))
    }

    @Test fun assetPath() {
        assertEquals("assets/audio/rendered/inhale.wav", SoundKeyMap.assetPath("inhale"))
        SoundKeyMap.allNames.forEach { assertEquals("assets/audio/rendered/$it.wav", SoundKeyMap.assetPath(it)) }
    }
}
