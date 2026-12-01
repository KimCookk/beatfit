package io.github.kimcookk.rep_breath.host

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.session.MediaSession
import io.github.kimcookk.rep_breath.MainActivity
import io.github.kimcookk.rep_breath.R
import io.github.kimcookk.rep_breath.WorkoutService

class NotificationFactory(private val context: Context) {
    companion object {
        const val CHANNEL_ID = "workout"
    }

    fun ensureChannel() {
        val nm = context.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(CHANNEL_ID, "운동 진행", NotificationManager.IMPORTANCE_LOW).apply {
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(channel)
    }

    fun build(state: String, text: String, token: MediaSession.Token?): Notification {
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_breath)
            .setContentTitle(NotificationText.APP_NAME)
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        val actions = NotificationText.actionsFor(state)
        for (a in actions) {
            val intentAction = when (a) {
                NotificationText.Action.PAUSE -> WorkoutService.ACTION_PAUSE
                NotificationText.Action.RESUME -> WorkoutService.ACTION_RESUME
                NotificationText.Action.STOP -> WorkoutService.ACTION_STOP
            }
            val pi = PendingIntent.getService(
                context, a.ordinal + 1,
                Intent(context, WorkoutService::class.java).setAction(intentAction),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            builder.addAction(Notification.Action.Builder(null, NotificationText.label(a), pi).build())
        }
        val style = Notification.MediaStyle()
        if (token != null) style.setMediaSession(token)
        if (actions.isNotEmpty()) style.setShowActionsInCompactView(*IntArray(actions.size) { it })
        builder.setStyle(style)
        return builder.build()
    }
}
