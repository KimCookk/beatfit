package io.github.kimcookk.rep_breath

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.github.kimcookk.rep_breath.host.EngineHost
import io.github.kimcookk.rep_breath.host.WorkoutController
import org.json.JSONArray
import org.json.JSONObject

/**
 * DEBUG BUILDS ONLY (debug source set + debug manifest; absent from profile and release).
 * `am broadcast -n com.kts.beatfitapp/io.github.kimcookk.rep_breath.DebugControlReceiver
 *   -a io.github.kimcookk.rep_breath.DEBUG_START --es plan '<plan json>'` (also DEBUG_PAUSE/RESUME/STOP).
 */
class DebugControlReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            "io.github.kimcookk.rep_breath.DEBUG_START" -> {
                val plan = intent.getStringExtra("plan") ?: return
                @Suppress("UNCHECKED_CAST")
                val map = toKotlin(JSONObject(plan)) as Map<String, Any?>
                WorkoutController.start(context.applicationContext, mapOf("plan" to map))
            }
            "io.github.kimcookk.rep_breath.DEBUG_PAUSE" -> EngineHost.pause()
            "io.github.kimcookk.rep_breath.DEBUG_RESUME" -> EngineHost.resume()
            "io.github.kimcookk.rep_breath.DEBUG_STOP" -> EngineHost.stop()
        }
    }

    private fun toKotlin(v: Any?): Any? = when (v) {
        JSONObject.NULL -> null
        is JSONObject -> v.keys().asSequence().associateWith { toKotlin(v.get(it)) }
        is JSONArray -> (0 until v.length()).map { toKotlin(v.get(it)) }
        else -> v
    }
}
