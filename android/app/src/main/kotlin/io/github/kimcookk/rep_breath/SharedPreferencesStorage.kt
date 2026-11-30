package io.github.kimcookk.rep_breath

import android.content.Context
import io.github.kimcookk.rep_breath.engine.SettingsStorage

/** [SettingsStorage] backed by SharedPreferences: one string under the `workoutConfig` key. */
class SharedPreferencesStorage(context: Context) : SettingsStorage {
    private val prefs = context.applicationContext.getSharedPreferences("settings", Context.MODE_PRIVATE)

    override fun read(): String? = prefs.getString(KEY, null)

    override fun write(json: String): Boolean = prefs.edit().putString(KEY, json).commit()

    private companion object {
        const val KEY = "workoutConfig"
    }
}
