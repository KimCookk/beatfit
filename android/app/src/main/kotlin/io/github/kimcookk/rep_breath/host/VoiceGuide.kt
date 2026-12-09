package io.github.kimcookk.rep_breath.host

import android.content.Context
import android.media.AudioAttributes
import android.os.Handler
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.github.kimcookk.rep_breath.engine.KoreanNumbers
import io.github.kimcookk.rep_breath.engine.ReminderSpeaker
import io.github.kimcookk.rep_breath.engine.ReminderSpeechOutput
import io.github.kimcookk.rep_breath.engine.Voice
import java.util.Locale

/**
 * Korean voice guide on android.speech.tts.TextToSpeech. Must be constructed on the engine thread
 * ([engineHandler]); TTS init and listener callbacks arrive on other threads and are re-posted there, then
 * dropped when their generation is stale. Reminder cues are queued as separate utterances with a silent
 * utterance as the gap; completion is the LAST cue's real `onDone`.
 */
class VoiceGuide(
    private val context: Context,
    private val engineHandler: Handler,
    /** Called on the engine thread with a Korean message when the speech engine died. */
    private val onFatal: (String) -> Unit,
) : Voice, ReminderSpeechOutput {

    private class Handle(val id: String, val generation: Long, val isLast: Boolean)

    override val reminder: ReminderSpeaker = ReminderSpeaker(this)

    @Volatile private var initDone = false
    @Volatile private var koreanAvailable = false

    /** True once TTS init finished (successfully or not). */
    val ready: Boolean get() = initDone

    override val hasKoreanVoice: Boolean get() = koreanAvailable

    /** Set by the host while a session is active, so a late init failure ends it. */
    @Volatile var sessionActive = false

    private var tts: TextToSpeech? = null
    private var generation = 0L
    private var seq = 0L
    private val cues = HashMap<String, Handle>() // utterance id -> reminder cue handle
    private val gaps = HashMap<String, Handle>() // gap utterance id -> the cue it follows

    fun ensureCreated() {
        if (tts != null) return
        initDone = false
        koreanAvailable = false
        RepLog.d { "tts create" }
        lateinit var created: TextToSpeech
        // The callback is re-posted to the engine thread, which is where `created` is assigned, so it is set by then.
        created = TextToSpeech(context) { status -> engineHandler.post { onInit(created, status) } }
        tts = created
    }

    private fun onInit(t: TextToSpeech, status: Int) {
        if (t !== tts) return // callback of an instance that was already discarded
        if (status != TextToSpeech.SUCCESS) {
            RepLog.e { "tts init status=$status (failed)" }
            koreanAvailable = false
            initDone = true
            val wasActive = sessionActive
            discard() // the next begin recreates TextToSpeech
            initDone = true // this attempt is over: a waiting begin proceeds and reports the Korean error
            if (wasActive) onFatal(TtsErrorPolicy.ENGINE_RESET_MESSAGE)
            return
        }
        t.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build())
        t.setOnUtteranceProgressListener(listener)
        val avail = t.isLanguageAvailable(Locale.KOREA)
        val set = t.setLanguage(Locale.KOREA)
        koreanAvailable = TtsErrorPolicy.isKoreanAvailable(avail) && TtsErrorPolicy.isKoreanAvailable(set)
        initDone = true
        RepLog.d { "tts init status=$status koKR=$avail setLanguage=$set engine=${t.defaultEngine} available=$koreanAvailable" }
    }

    fun shutdown() {
        reminder.stop()
        discard()
    }

    /** Releases the TextToSpeech binding; stale callbacks are dropped by the generation bump. */
    private fun discard() {
        generation += 1
        cues.clear()
        gaps.clear()
        tts?.shutdown()
        tts = null
        initDone = false
        koreanAvailable = false
        RepLog.d { "tts shutdown" }
    }

    // MARK: ReminderSpeechOutput

    override fun stopImmediately() {
        generation += 1
        cues.clear()
        gaps.clear()
        tts?.takeIf { initDone }?.stop()
    }

    override fun enqueue(text: String, postDelaySeconds: Double): Any {
        val i = ++seq
        val handle = Handle("rem-$generation-$i", generation, isLast = postDelaySeconds <= 0.0)
        cues[handle.id] = handle
        val t = tts
        if (t == null || !initDone) {
            failAsync(TtsErrorPolicy.ENGINE_RESET_MESSAGE, "enqueue before init")
            return handle
        }
        val r = t.speak(text, TextToSpeech.QUEUE_ADD, null, handle.id)
        RepLog.d { "tts enqueue id=${handle.id} last=${handle.isLast} gapSec=$postDelaySeconds speak=$r" }
        if (r == TextToSpeech.ERROR) failAsync(TtsErrorPolicy.ENGINE_RESET_MESSAGE, "speak returned ERROR")
        if (postDelaySeconds > 0.0) {
            val gapId = "gap-$generation-$i"
            gaps[gapId] = handle
            t.playSilentUtterance((postDelaySeconds * 1000).toLong(), TextToSpeech.QUEUE_ADD, gapId)
        }
        return handle
    }

    private fun failAsync(message: String, why: String) {
        RepLog.e { "tts fatal: $why" }
        engineHandler.post { fatal(message) }
    }

    /** Ends the session with [message] and drops the (dead) engine so the next session recreates it. */
    private fun fatal(message: String) {
        onFatal(message)
        discard()
    }

    // MARK: Voice

    override fun speakCountdownNumber(n: Int) = speakFlush(KoreanNumbers.sinoKorean(n), "cd")

    override fun speakRepCount(count: Int) = speakFlush(KoreanNumbers.ordinal(count), "rc")

    private fun speakFlush(text: String, prefix: String) {
        if (text.isEmpty()) return
        val t = tts?.takeIf { initDone } ?: return
        val id = "$prefix-$generation-${++seq}"
        val r = t.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
        RepLog.d { "tts speak id=$id text=$text result=$r" }
        if (r == TextToSpeech.ERROR) failAsync(TtsErrorPolicy.ENGINE_RESET_MESSAGE, "speak returned ERROR")
    }

    override fun stopSpeaking() {
        reminder.stop() // clears tracking first, then stopImmediately() flushes the engine
        tts?.takeIf { initDone }?.stop()
    }

    // MARK: Binder-thread callbacks -> engine thread

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) = post(utteranceId) { id ->
            val h = cues[id]
            RepLog.d { "tts onStart id=$id" }
            if (h != null) reminder.didStart(h)
        }

        override fun onDone(utteranceId: String?) = post(utteranceId) { id ->
            RepLog.d { "tts onDone id=$id" }
            val cue = cues[id]
            if (cue != null) {
                reminder.didFinish(cue)
            } else {
                gaps[id]?.let { reminder.didProgress(it) }
            }
        }

        override fun onStop(utteranceId: String?, interrupted: Boolean) = post(utteranceId) { id ->
            RepLog.d { "tts onStop id=$id interrupted=$interrupted" }
        }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) = onError(utteranceId, TextToSpeech.ERROR)

        override fun onError(utteranceId: String?, errorCode: Int) = post(utteranceId) { id ->
            handleError(id, errorCode)
        }

        override fun onRangeStart(utteranceId: String?, start: Int, end: Int, frame: Int) = post(utteranceId) { id ->
            cues[id]?.let { reminder.didProgress(it) }
        }

        private fun post(utteranceId: String?, block: (String) -> Unit) {
            val id = utteranceId ?: return
            val gen = TtsErrorPolicy.generationOf(id)
            engineHandler.post {
                // Guard: callbacks of a cleared/old generation are dropped.
                if (gen != null && !TtsErrorPolicy.acceptsCallback(gen, generation)) return@post
                block(id)
            }
        }
    }

    private fun handleError(id: String, code: Int) {
        val cue = cues[id]
        if (cue == null && !gaps.containsKey(id)) {
            RepLog.w { "tts onError id=$id code=$code (non-reminder)" }
            if (TtsErrorPolicy.decideOther(code) == TtsErrorPolicy.Decision.FATAL) fatal(TtsErrorPolicy.ENGINE_RESET_MESSAGE)
            return
        }
        val decision = if (cue != null) TtsErrorPolicy.decideReminderCue(cue.isLast, code) else TtsErrorPolicy.decideOther(code)
        RepLog.w { "tts onError id=$id code=$code decision=$decision" }
        when (decision) {
            TtsErrorPolicy.Decision.FATAL -> fatal(TtsErrorPolicy.ENGINE_RESET_MESSAGE)
            TtsErrorPolicy.Decision.SKIP_FINISH -> cue?.let { reminder.didFinish(it) }
            TtsErrorPolicy.Decision.SKIP_PROGRESS -> (cue ?: gaps[id])?.let { reminder.didProgress(it) }
            TtsErrorPolicy.Decision.IGNORE -> {}
        }
    }
}
