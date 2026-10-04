package app.ridegether.ridegether_v2.alerts

/** Commands applied to the durable set of locally-unacknowledged active SOS IDs. */
sealed interface RideAlertCommand {
    data class Activate(val eventId: String) : RideAlertCommand

    data class Acknowledge(val eventId: String) : RideAlertCommand

    data class Resolve(val eventId: String) : RideAlertCommand

    data object StopRide : RideAlertCommand
}

/** Pure reducer for the active-SOS-alarm set. Urgent audio continues while the result is non-empty. */
object RideAlertReducer {
    fun present(
        active: Set<String>,
        eventId: String,
        activate: Boolean,
        acknowledged: Boolean,
        locallyAcknowledged: Boolean = false,
    ): Set<String> =
        if (activate && !acknowledged && !locallyAcknowledged) {
            reduce(active, RideAlertCommand.Activate(eventId))
        } else if (acknowledged || locallyAcknowledged) {
            reduce(active, RideAlertCommand.Acknowledge(eventId))
        } else {
            active
        }

    fun reduce(activeSosIds: Set<String>, command: RideAlertCommand): Set<String> =
        when (command) {
            is RideAlertCommand.Activate -> activeSosIds + command.eventId
            is RideAlertCommand.Acknowledge -> activeSosIds - command.eventId
            is RideAlertCommand.Resolve -> activeSosIds - command.eventId
            RideAlertCommand.StopRide -> emptySet()
        }
}
