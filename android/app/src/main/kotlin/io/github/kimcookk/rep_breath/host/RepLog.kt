package io.github.kimcookk.rep_breath.host

import android.util.Log
import io.github.kimcookk.rep_breath.BuildConfig

/** Engine debug log (tag `RepEngine`). Compiled in for debug and profile builds only (BuildConfig.ENGINE_LOG). */
object RepLog {
    const val TAG = "RepEngine"
    fun d(msg: String) {
        if (BuildConfig.ENGINE_LOG) Log.d(TAG, msg)
    }
    fun w(msg: String) {
        if (BuildConfig.ENGINE_LOG) Log.w(TAG, msg)
    }
    fun e(msg: String, t: Throwable? = null) {
        if (BuildConfig.ENGINE_LOG) Log.e(TAG, msg, t)
    }
}
