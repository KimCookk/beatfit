package io.github.kimcookk.rep_breath.host

/** Pure interruption decisions (iOS parity: pause on interruption, never auto-resume). */
object InterruptionPolicy {
    enum class Action { PAUSE, IGNORE }

    // AudioManager.AUDIOFOCUS_* values.
    const val FOCUS_GAIN = 1
    const val FOCUS_LOSS = -1
    const val FOCUS_LOSS_TRANSIENT = -2
    const val FOCUS_LOSS_TRANSIENT_CAN_DUCK = -3

    /** LOSS and LOSS_TRANSIENT pause; a duck request from another app and any GAIN (no auto-resume) are ignored. */
    fun onFocusChange(change: Int): Action = when (change) {
        FOCUS_LOSS, FOCUS_LOSS_TRANSIENT -> Action.PAUSE
        else -> Action.IGNORE
    }

    /** ACTION_AUDIO_BECOMING_NOISY (headphones unplugged, Bluetooth gone). */
    fun onNoisy(): Action = Action.PAUSE

    /** Focus was permanently lost earlier: it must be requested again before a resume. */
    fun mustRequestBeforeResume(focusLost: Boolean): Boolean = focusLost

    fun isPermanentLoss(change: Int): Boolean = change == FOCUS_LOSS
}
