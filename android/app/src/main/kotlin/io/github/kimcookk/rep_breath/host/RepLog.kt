package io.github.kimcookk.rep_breath.host
import android.util.Log
import io.github.kimcookk.rep_breath.BuildConfig
/** Engine debug log (tag `RepEngine`). Compiled in for debug and profile builds only (BuildConfig.ENGINE_LOG); messages are built lazily. */
object RepLog {
    const val TAG = "RepEngine"
    inline fun d(msg: () -> String) {
        if (BuildConfig.ENGINE_LOG) Log.d(TAG, msg())
    }
    inline fun w(msg: () -> String) {
        if (BuildConfig.ENGINE_LOG) Log.w(TAG, msg())
    }
    inline fun e(t: Throwable? = null, msg: () -> String) {
        if (BuildConfig.ENGINE_LOG) Log.e(TAG, msg(), t)
    }
}
