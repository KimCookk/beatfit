package io.github.kimcookk.rep_breath.host

/** Pure mapping from a snapshot to the notification content and its actions. */
object NotificationText {
    const val APP_NAME = "비트핏"

    enum class Action { PAUSE, RESUME, STOP }

    private val activeStates = setOf(
        "reminder", "transition", "countdown", "breathingPreparation", "firstPhase", "secondPhase", "repCompleted")

    fun isActive(state: String) = state in activeStates

    fun isPaused(state: String) = state == "paused"

    /** Korean one-line status. Empty for states that have no notification (idle and terminal). */
    fun of(state: String, phaseLabel: String, repCount: Int): String {
        val reps = if (repCount > 0) " · ${repCount}회" else ""
        return when (state) {
            "reminder" -> "안내 중"
            "transition", "countdown" -> "준비 중"
            "breathingPreparation", "firstPhase", "secondPhase" ->
                "운동 중" + (if (phaseLabel.isNotBlank()) " · $phaseLabel" else "") + reps
            "repCompleted" -> if (repCount > 0) "${repCount}회 완료" else "운동 중"
            "paused" -> "일시정지$reps"
            else -> ""
        }
    }

    /** The action pair valid in [state]: pause+stop while active, resume+stop while paused. */
    fun actionsFor(state: String): List<Action> = when {
        isActive(state) -> listOf(Action.PAUSE, Action.STOP)
        isPaused(state) -> listOf(Action.RESUME, Action.STOP)
        else -> emptyList()
    }

    fun label(action: Action): String = when (action) {
        Action.PAUSE -> "일시정지"
        Action.RESUME -> "재개"
        Action.STOP -> "정지"
    }
}
