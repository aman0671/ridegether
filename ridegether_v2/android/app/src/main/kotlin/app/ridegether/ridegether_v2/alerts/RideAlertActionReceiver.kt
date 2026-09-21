package app.ridegether.ridegether_v2.alerts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Non-exported receiver for ride-alert notification actions. Commits durable local state and
 * updates the running service even when no Dart listener is attached, then forwards the action
 * to [RideAlertBridge] so an already-running Dart isolate reacts immediately.
 */
class RideAlertActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        when (intent.action) {
            ACTION_ACKNOWLEDGE -> {
                val store = RideAlertStore(context)
                val rideId = store.rideId
                val memberId = store.memberId
                if (rideId == null || memberId == null) {
                    RideAlertBridge.current()?.dispatchAction(
                        mapOf("type" to "acknowledgeFailed", "eventId" to eventId),
                    )
                    return
                }
                try {
                    store.addPendingAcknowledgement(
                        RideAlertStore.PendingAck(
                            rideId = rideId,
                            eventId = eventId,
                            memberId = memberId,
                            acknowledgedAtEpochMs = System.currentTimeMillis(),
                        ),
                    )
                } catch (_: Throwable) {
                    RideAlertBridge.current()?.dispatchAction(
                        mapOf("type" to "acknowledgeFailed", "eventId" to eventId),
                    )
                    return
                }
                if (RideAlertService.isRunning) {
                    context.startService(RideAlertService.intentForAcknowledge(context, eventId))
                }
                RideAlertBridge.current()?.dispatchAction(mapOf("type" to "acknowledge", "eventId" to eventId))
            }
        }
    }

    companion object {
        const val ACTION_ACKNOWLEDGE = "app.ridegether.ridegether_v2.alerts.action.ACKNOWLEDGE"
        const val EXTRA_EVENT_ID = "event_id"
    }
}
