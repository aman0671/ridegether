package app.ridegether.ridegether_v2.auto

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.app.NotificationManager
import androidx.core.app.RemoteInput
import app.ridegether.ridegether_v2.alerts.RideAlertBridge

/**
 * Receives the transcribed text from Android Auto's own voice-reply prompt (see
 * [RideGetherVoiceReplyPrompt]). Non-exported: only the system can deliver this intent via the
 * [android.app.PendingIntent] attached to the reply notification action.
 */
class RideGetherVoiceReplyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(EXTRA_VOICE_REPLY)
        context.getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
        val sanitized = RideGetherVoiceReplyValidation.sanitize(text) ?: return
        RideAlertBridge.current()?.dispatchAction(mapOf("type" to "submitVoiceText", "text" to sanitized))
    }

    companion object {
        const val ACTION_REPLY = "app.ridegether.ridegether_v2.auto.action.REPLY"
        const val ACTION_MARK_AS_READ = "app.ridegether.ridegether_v2.auto.action.MARK_AS_READ"
        const val EXTRA_VOICE_REPLY = "voice_reply_text"
        const val NOTIFICATION_ID = 1004
    }
}
