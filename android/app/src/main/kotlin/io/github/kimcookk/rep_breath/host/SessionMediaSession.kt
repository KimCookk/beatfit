package io.github.kimcookk.rep_breath.host

import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState

/** Platform MediaSession (no AndroidX) for lock-screen and media-key controls. */
class SessionMediaSession(context: Context) {
    private val session = MediaSession(context, "rep_breath.session")

    val token: MediaSession.Token get() = session.sessionToken

    init {
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = EngineHost.resume()
            override fun onPause() = EngineHost.pause()
            override fun onStop() = EngineHost.stop()
        })
        session.isActive = true
        RepLog.d { "mediasession active" }
    }

    fun update(state: String, phaseLabel: String) {
        val playing = NotificationText.isActive(state)
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, NotificationText.APP_NAME)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, phaseLabel)
                .build())
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_STOP)
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    PlaybackState.PLAYBACK_POSITION_UNKNOWN,
                    1f)
                .build())
    }

    fun release() {
        session.isActive = false
        session.release()
        RepLog.d { "mediasession released" }
    }
}
