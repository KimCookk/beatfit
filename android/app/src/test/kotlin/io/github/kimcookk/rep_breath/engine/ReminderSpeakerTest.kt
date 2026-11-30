package io.github.kimcookk.rep_breath.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class FakeSpeechOutput : ReminderSpeechOutput {
    val enqueued = mutableListOf<String>()
    val handles = mutableListOf<Any>()
    val postDelays = mutableListOf<Double>()
    var stopCount = 0
    override fun stopImmediately() { stopCount += 1 }
    override fun enqueue(text: String, postDelaySeconds: Double): Any {
        val h = Any()
        enqueued.add(text); handles.add(h); postDelays.add(postDelaySeconds)
        return h
    }
}

/** Port of the iOS ReminderSpeakerTests (fake output, no TTS). */
class ReminderSpeakerTest {
    private lateinit var output: FakeSpeechOutput
    private lateinit var speaker: ReminderSpeaker
    private val started = mutableListOf<Int>()
    private var progressCount = 0
    private var finishedCount = 0

    @Before
    fun setUp() {
        output = FakeSpeechOutput()
        speaker = ReminderSpeaker(output)
        started.clear(); progressCount = 0; finishedCount = 0
    }

    private fun recording() = ReminderCallbacks(
        cueStarted = { started.add(it) }, progressed = { progressCount += 1 }, finished = { finishedCount += 1 },
    )

    @Test
    fun playsAllMessagesInOrderWithOneFlush() {
        speaker.play(listOf("a", "b", "c"), recording())
        assertEquals(listOf("a", "b", "c"), output.enqueued)
        assertEquals(1, output.stopCount)
        assertTrue(speaker.isPlaying)
    }

    @Test
    fun gapOnEveryCueExceptLast() {
        val gap = SessionTimeline.REMINDER_CUE_GAP_SECONDS
        assertTrue(gap > 0)
        assertTrue(gap * 1e9 < SessionTimeline.REMINDER_STALL_TIMEOUT_NS)
        speaker.play(listOf("a", "b", "c"), recording())
        assertEquals(listOf(gap, gap, 0.0), output.postDelays)
    }

    @Test
    fun singleCueHasNoGap() {
        speaker.play(listOf("a"), recording())
        assertEquals(listOf(0.0), output.postDelays)
    }

    @Test
    fun completesOnlyOnLastDidFinish() {
        speaker.play(listOf("a", "b", "c"), recording())
        val h = output.handles
        speaker.didStart(h[0])
        assertEquals(listOf(0), started)
        speaker.didFinish(h[0])
        speaker.didFinish(h[1])
        assertEquals(0, finishedCount)
        speaker.didStart(h[2])
        assertEquals(listOf(0, 2), started)
        speaker.didFinish(h[2])
        assertEquals(1, finishedCount)
        assertFalse(speaker.isPlaying)
        speaker.didFinish(h[2])
        speaker.didCancel(h[2])
        assertEquals(1, finishedCount)
    }

    @Test
    fun stopDuringReminderIgnoresLateCompletion() {
        speaker.play(listOf("a", "b", "c"), recording())
        val h = output.handles
        speaker.didStart(h[0])
        speaker.stop()
        assertEquals(2, output.stopCount)
        assertFalse(speaker.isPlaying)
        speaker.didFinish(h[2])
        speaker.didCancel(h[0])
        assertEquals(0, finishedCount)
    }

    @Test
    fun replayAfterStopIgnoresPreviousPlay() {
        speaker.play(listOf("a1", "a2"), recording())
        val a = output.handles.toList()
        speaker.stop()
        speaker.play(listOf("b1", "b2"), recording())
        val b = output.handles.takeLast(2)
        speaker.didFinish(a[1])
        assertEquals(0, finishedCount)
        speaker.didFinish(b[1])
        assertEquals(1, finishedCount)
        speaker.didFinish(b[1])
        assertEquals(1, finishedCount)
    }

    @Test
    fun singleMessageCompletes() {
        speaker.play(listOf("a"), recording())
        speaker.didFinish(output.handles[0])
        assertEquals(1, finishedCount)
    }

    @Test
    fun emptyPlayIsNoOp() {
        speaker.play(emptyList(), recording())
        assertEquals(emptyList<String>(), output.enqueued)
        assertFalse(speaker.isPlaying)
        assertEquals(emptyList<Int>(), started)
        assertEquals(0, progressCount)
        assertEquals(0, finishedCount)
    }

    @Test
    fun progressOnlyForTrackedUtterances() {
        speaker.play(listOf("a", "b"), recording())
        speaker.didProgress(output.handles[0])
        assertEquals(1, progressCount)
        speaker.didProgress(Any())
        speaker.didStart(Any())
        assertEquals(1, progressCount)
        assertEquals(emptyList<Int>(), started)
    }

    @Test
    fun nonLastFinishCountsAsProgress() {
        speaker.play(listOf("a", "b"), recording())
        speaker.didFinish(output.handles[0])
        assertEquals(1, progressCount)
        assertEquals(0, finishedCount)
    }
}
