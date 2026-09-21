package app.ridegether.ridegether_v2.alerts

/** Silence is a subsequent operation; a failed disk commit cannot reach it. */
object DurableAlertWrite {
    fun perform(commit: () -> Boolean, rollback: () -> Unit) {
        if (!commit()) {
            rollback()
            error("Could not save acknowledgement. Try again; the alarm remains active.")
        }
    }
}

/** Native deduplication also covers duplicate channel commands and sticky service recovery. */
object RideMessagePolicy {
    fun consume(eventId: String, handled: Set<String>, activeSosIds: Set<String>): Boolean =
        eventId.isNotBlank() && eventId !in handled && activeSosIds.isEmpty()
}

object RideAlertRecovery {
    fun active(stored: Set<String>, pending: Set<String>): Set<String> = stored - pending
}
