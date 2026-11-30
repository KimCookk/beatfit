package io.github.kimcookk.rep_breath.engine

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Where the settings blob lives. The Android implementation wraps SharedPreferences. */
interface SettingsStorage {
    fun read(): String?

    /** Writes synchronously; false when the write failed. */
    fun write(json: String): Boolean
}

/**
 * Persists the whole settings dictionary as one `workoutConfig` JSON string, like the iOS
 * `UserDefaults["workoutConfig"]`. Every load and save goes through [SessionTimeline.validatedSettings],
 * so unknown keys (including any old stub keys) are dropped and values are clamped.
 */
class SettingsStore(private val storage: SettingsStorage) {
    /** Never throws: a missing or unreadable blob loads as the defaults. */
    fun load(): Map<String, Any> = SessionTimeline.validatedSettings(parse(storage.read()))

    /** Replaces the whole blob with the validated values. */
    fun save(values: Map<String, Any?>) {
        val validated = SessionTimeline.validatedSettings(values)
        check(storage.write(toJson(validated).toString())) { "Could not save settings" }
    }

    private fun parse(stored: String?): Map<String, Any?> {
        if (stored == null) return emptyMap()
        return try {
            fromJson(JSONObject(stored))
        } catch (e: JSONException) {
            emptyMap()
        }
    }

    private fun fromJson(obj: JSONObject): Map<String, Any?> {
        val out = linkedMapOf<String, Any?>()
        for (key in obj.keys()) out[key] = fromJsonValue(obj.get(key))
        return out
    }

    private fun fromJsonValue(v: Any?): Any? = when (v) {
        JSONObject.NULL -> null
        is JSONObject -> fromJson(v)
        is JSONArray -> (0 until v.length()).map { fromJsonValue(v.get(it)) }
        else -> v
    }

    private fun toJson(values: Map<String, Any?>): JSONObject {
        val obj = JSONObject()
        for ((k, v) in values) obj.put(k, toJsonValue(v))
        return obj
    }

    private fun toJsonValue(v: Any?): Any? = when (v) {
        null -> JSONObject.NULL
        is Map<*, *> -> {
            val o = JSONObject()
            for ((k, value) in v) o.put(k as String, toJsonValue(value))
            o
        }
        is List<*> -> JSONArray().also { a -> v.forEach { a.put(toJsonValue(it)) } }
        else -> v
    }
}
