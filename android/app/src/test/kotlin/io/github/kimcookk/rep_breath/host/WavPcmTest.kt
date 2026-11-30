package io.github.kimcookk.rep_breath.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

class WavPcmTest {
    @Test fun parsesRenderedTickHeader() {
        val f = File("../../assets/audio/rendered/tick_active.wav")
        val clip = WavPcm.parse(f.readBytes())
        assertNotNull(clip)
        assertEquals(44100, clip!!.sampleRate)
        assertEquals(1, clip.channels)
        assertEquals(17640, clip.pcm.size) // 0x44e8 data bytes
    }

    @Test fun rejectsGarbage() {
        assertNull(WavPcm.parse(ByteArray(4)))
        assertNull(WavPcm.parse(ByteArray(64)))
    }
}
