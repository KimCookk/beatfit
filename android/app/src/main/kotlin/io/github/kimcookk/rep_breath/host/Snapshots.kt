package io.github.kimcookk.rep_breath.host

/** Pure helpers over the snapshot maps the engine emits. */
object Snapshots {
    val idle: Map<String, Any?> = mapOf(
        "state" to "idle",
        "repCount" to 0,
        "currentPhaseLabel" to "",
        "isPreview" to false,
        "message" to null)

    fun stoppedMap(): Map<String, Any?> = mapOf(
        "state" to "stopped",
        "repCount" to 0,
        "currentPhaseLabel" to "",
        "isPreview" to false,
        "message" to null)

    fun state(snapshot: Map<String, Any?>): String = snapshot["state"] as? String ?: "idle"

    fun isTerminal(state: String): Boolean = state == "stopped" || state == "completed" || state == "error"
}
