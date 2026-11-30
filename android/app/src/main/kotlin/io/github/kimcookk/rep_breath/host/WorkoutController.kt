package io.github.kimcookk.rep_breath.host

import android.content.Context

/** Single entry for starting a session (channel and debug hook share it). */
object WorkoutController {
    fun start(context: Context, arguments: Map<String, Any?>) {
        EngineHost.attach(context)
        EngineHost.begin(arguments)
    }
}
