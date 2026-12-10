package app.ridegether.ridegether_v2.alerts

/** Updated by MainActivity so a new location foreground service starts only from a visible UI. */
internal class RideAlertForegroundGate {
    var activityVisible: Boolean = false
        private set
    private val pending = mutableSetOf<() -> Unit>()

    fun whenVisible(action: () -> Unit): Boolean {
        if (activityVisible) {
            action()
            return false
        }
        pending.add(action)
        return true
    }

    fun cancel(action: () -> Unit): Boolean = pending.remove(action)

    fun markVisible() {
        activityVisible = true
        val actions = pending.toList()
        pending.clear()
        actions.forEach { it() }
    }

    fun markHidden() {
        activityVisible = false
    }
}

object RideAlertForegroundReadiness {
    private val gate = RideAlertForegroundGate()
    val activityVisible: Boolean get() = gate.activityVisible
    fun whenVisible(action: () -> Unit): Boolean = gate.whenVisible(action)
    fun cancel(action: () -> Unit): Boolean = gate.cancel(action)
    fun markVisible() = gate.markVisible()
    fun markHidden() = gate.markHidden()
}
