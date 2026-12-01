package io.github.kimcookk.rep_breath.host

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler

/**
 * Audio focus (held for the whole session, including pause) plus the noisy-route receiver. All callbacks
 * run on the engine [handler]; [onPause] is the same `engine.pause()` the channel uses.
 */
class FocusController(
    private val context: Context,
    private val handler: Handler,
    private val onPause: () -> Unit,
) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var request: AudioFocusRequest? = null
    private var lost = false
    private var receiver: BroadcastReceiver? = null

    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        RepLog.d { "focus change=$change" }
        if (InterruptionPolicy.isPermanentLoss(change)) lost = true
        if (InterruptionPolicy.onFocusChange(change) == InterruptionPolicy.Action.PAUSE) onPause()
    }

    fun start() {
        requestFocus()
        registerNoisy()
    }

    /** Called before a resume: re-request only if a permanent LOSS dropped it. */
    fun beforeResume() {
        if (InterruptionPolicy.mustRequestBeforeResume(lost)) requestFocus()
    }

    private fun requestFocus() {
        abandonRequest()
        val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build())
            .setOnAudioFocusChangeListener(listener, handler)
            .build()
        val result = audio.requestAudioFocus(req)
        // A failed request is logged and the session continues (no new user-visible rule).
        RepLog.d { "focus request result=$result (1=granted 0=failed 2=delayed)" }
        request = req
        lost = result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED && lost
        if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) lost = false
    }

    private fun abandonRequest() {
        request?.let { audio.abandonAudioFocusRequest(it) }
        request = null
    }

    private fun registerNoisy() {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, intent: Intent?) {
                RepLog.d { "noisy route" }
                if (InterruptionPolicy.onNoisy() == InterruptionPolicy.Action.PAUSE) onPause()
            }
        }
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(r, filter, null, handler, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(r, filter, null, handler)
        }
        receiver = r
    }

    /** Terminal: abandon focus and unregister the receiver. Idempotent. */
    fun release() {
        if (request != null) RepLog.d { "focus abandon" }
        abandonRequest()
        receiver?.let { runCatching { context.unregisterReceiver(it) } }
        receiver = null
    }
}
