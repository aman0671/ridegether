package app.ridegether.ridegether_v2.auto

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput

/**
 * Posts the "Custom" message prompt using Android Auto's own supported voice-reply path: a
 * [RemoteInput]-backed notification action. The host offers dictation only while driving; no
 * keyboard is shown. See docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md.
 */
object RideGetherVoiceReplyPrompt {
    private const val CHANNEL_ID = "ride_voice_reply"

    fun show(context: Context) {
        val notificationManager =
            context.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notificationManager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Ride voice message",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
        val remoteInput =
            RemoteInput.Builder(RideGetherVoiceReplyReceiver.EXTRA_VOICE_REPLY)
                .setLabel("Message your ride group")
                .build()
        // RemoteInput results require a mutable PendingIntent.
        val pendingIntent =
            PendingIntent.getBroadcast(
                context,
                0,
                Intent(context, RideGetherVoiceReplyReceiver::class.java).apply {
                    action = RideGetherVoiceReplyReceiver.ACTION_REPLY
                },
                PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        val replyAction =
            NotificationCompat.Action.Builder(
                    android.R.drawable.ic_btn_speak_now,
                    "Reply",
                    pendingIntent,
                )
                .addRemoteInput(remoteInput)
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                .setShowsUserInterface(false)
                .build()
        val markReadIntent =
            PendingIntent.getBroadcast(
                context,
                1,
                Intent(context, RideGetherVoiceReplyReceiver::class.java).apply {
                    action = RideGetherVoiceReplyReceiver.ACTION_MARK_AS_READ
                },
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        val markReadAction =
            NotificationCompat.Action.Builder(0, "Mark as read", markReadIntent)
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
                .setShowsUserInterface(false)
                .build()
        val group = Person.Builder().setName("Ride group").build()
        val notification =
            NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("Message your ride group")
                .setContentText("Tap Reply, then speak your message.")
                .addAction(replyAction)
                .addAction(markReadAction)
                .setStyle(
                    NotificationCompat.MessagingStyle(group)
                        .setConversationTitle("RideGether group")
                        .setGroupConversation(true)
                        .addMessage("Speak a message to your ride group.", System.currentTimeMillis(), group),
                )
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setShortcutId("ride_group_messages")
                .setAutoCancel(true)
                .build()
        notificationManager.notify(RideGetherVoiceReplyReceiver.NOTIFICATION_ID, notification)
    }
}
