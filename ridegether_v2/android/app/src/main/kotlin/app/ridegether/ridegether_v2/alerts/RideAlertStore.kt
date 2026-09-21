package app.ridegether.ridegether_v2.alerts

import android.content.Context
import org.json.JSONArray

/**
 * Durable native ride-alert state: ride identity, the active-alarm set, the native pending
 * acknowledgement queue (source of truth for offline sync), and the opaque Dart recovery snapshot.
 */
class RideAlertStore(context: Context) {
    private val preferences =
        context.applicationContext.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)

    data class PendingAck(
        val rideId: String,
        val eventId: String,
        val memberId: String,
        val acknowledgedAtEpochMs: Long,
    )

    var rideId: String?
        get() = preferences.getString(KEY_RIDE_ID, null)
        set(value) = preferences.edit().putString(KEY_RIDE_ID, value).apply()

    var memberId: String?
        get() = preferences.getString(KEY_MEMBER_ID, null)
        set(value) = preferences.edit().putString(KEY_MEMBER_ID, value).apply()

    var activeSosIds: Set<String>
        get() {
            val raw = preferences.getString(KEY_ACTIVE_SOS, null) ?: return emptySet()
            val array = JSONArray(raw)
            return (0 until array.length()).mapTo(mutableSetOf()) { array.getString(it) }
        }
        set(value) {
            val array = JSONArray()
            value.forEach { array.put(it) }
            preferences.edit().putString(KEY_ACTIVE_SOS, array.toString()).apply()
        }

    var pendingAcknowledgements: List<PendingAck>
        get() {
            val raw = preferences.getString(KEY_PENDING_ACK, null) ?: return emptyList()
            val array = JSONArray(raw)
            return (0 until array.length()).map { index ->
                val item = array.getJSONObject(index)
                PendingAck(
                    rideId = item.getString("rideId"),
                    eventId = item.getString("eventId"),
                    memberId = item.getString("memberId"),
                    acknowledgedAtEpochMs = item.getLong("acknowledgedAtEpochMs"),
                )
            }
        }
        private set(value) {
            val array = JSONArray()
            value.forEach { item ->
                array.put(
                    org.json.JSONObject()
                        .put("rideId", item.rideId)
                        .put("eventId", item.eventId)
                        .put("memberId", item.memberId)
                        .put("acknowledgedAtEpochMs", item.acknowledgedAtEpochMs),
                )
            }
            preferences.edit().putString(KEY_PENDING_ACK, array.toString()).apply()
        }

    /** Upserts by (eventId, memberId) so a retried or notification-driven commit is idempotent. */
    fun addPendingAcknowledgement(item: PendingAck) {
        pendingAcknowledgements =
            pendingAcknowledgements.filterNot {
                it.eventId == item.eventId && it.memberId == item.memberId
            } + item
    }

    fun removePendingAcknowledgement(eventId: String, memberId: String) {
        pendingAcknowledgements =
            pendingAcknowledgements.filterNot { it.eventId == eventId && it.memberId == memberId }
    }

    /** Opaque Dart-owned recovery snapshot; this store never interprets its contents. */
    var snapshotJson: String?
        get() = preferences.getString(KEY_SNAPSHOT, null)
        set(value) = preferences.edit().putString(KEY_SNAPSHOT, value).apply()

    /** Explicit leave/end: clears all durable ride-alert state for this device. */
    fun clear() {
        preferences.edit().clear().apply()
    }

    private companion object {
        const val PREFERENCES_NAME = "ride_alert_state"
        const val KEY_RIDE_ID = "ride_id"
        const val KEY_MEMBER_ID = "member_id"
        const val KEY_ACTIVE_SOS = "active_sos_json"
        const val KEY_PENDING_ACK = "pending_ack_json"
        const val KEY_SNAPSHOT = "recovery_snapshot_json"
    }
}
