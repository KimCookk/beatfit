package io.github.kimcookk.rep_breath.host

/** Pure decisions about TextToSpeech errors and readiness. Error codes are the `TextToSpeech.ERROR_*` values. */
object TtsErrorPolicy {
    private val PREFIXES = listOf("rem-", "gap-", "cd-", "rc-")

    /** Same Korean text iOS shows for `mediaServicesWereReset`. */
    const val ENGINE_RESET_MESSAGE = "오디오 연결이 초기화됐어요. 다시 시작해주세요."

    const val ERROR_SERVICE = -4 // TextToSpeech.ERROR_SERVICE: the engine process died or disconnected

    enum class Decision {
        /** A non-last reminder cue failed: count it as liveness; the next queued cue still plays. */
        SKIP_PROGRESS,

        /** The last reminder cue failed: skip it and finish the stage now. */
        SKIP_FINISH,

        /** Countdown/rep-count utterance failed: log only. */
        IGNORE,

        /** Engine death: end the session with [ENGINE_RESET_MESSAGE]. */
        FATAL,
    }

    fun decideReminderCue(isLastCue: Boolean, errorCode: Int): Decision = when {
        errorCode == ERROR_SERVICE -> Decision.FATAL
        isLastCue -> Decision.SKIP_FINISH
        else -> Decision.SKIP_PROGRESS
    }

    fun decideOther(errorCode: Int): Decision = if (errorCode == ERROR_SERVICE) Decision.FATAL else Decision.IGNORE

    /** `TextToSpeech.isLanguageAvailable(Locale.KOREA) >= LANG_AVAILABLE (0)`. */
    fun isKoreanAvailable(isLanguageAvailableResult: Int): Boolean = isLanguageAvailableResult >= 0

    /** A callback belongs to the current generation only. */
    fun acceptsCallback(callbackGeneration: Long, currentGeneration: Long): Boolean =
        callbackGeneration == currentGeneration

    /** Generation encoded in `rem-`, `gap-`, `cd-` and `rc-` utterance ids (`<prefix>-<gen>-<i>`); null for other ids. */
    fun generationOf(id: String): Long? {
        if (PREFIXES.none { id.startsWith(it) }) return null
        return id.split('-').getOrNull(1)?.toLongOrNull()
    }
}
