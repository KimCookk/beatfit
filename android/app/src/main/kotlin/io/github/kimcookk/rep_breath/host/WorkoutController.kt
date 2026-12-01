package io.github.kimcookk.rep_breath.host

import android.content.Context
import android.content.Intent
import io.github.kimcookk.rep_breath.WorkoutService

/** Single entry for starting a session (channel and debug hook share it). */
object WorkoutController {
    fun start(context: Context, arguments: Map<String, Any?>) {
        EngineHost.attach(context)
        EngineHost.setPendingPlan(arguments)
        val intent = Intent(context, WorkoutService::class.java).setAction(WorkoutService.ACTION_START)
        try {
            context.startForegroundService(intent)
        } catch (t: Throwable) {
            // The session must not depend on the service being allowed to start (never blocks a workout).
            RepLog.e(t) { "startForegroundService failed; running without service" }
            EngineHost.takePendingPlan()?.let { EngineHost.begin(it) }
        }
    }
}
