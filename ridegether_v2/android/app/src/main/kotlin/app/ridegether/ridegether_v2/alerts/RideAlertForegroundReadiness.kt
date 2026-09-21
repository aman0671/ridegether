package app.ridegether.ridegether_v2.alerts

/** Updated by MainActivity so a new location foreground service starts only from a visible UI. */
object RideAlertForegroundReadiness {
    @Volatile var activityVisible: Boolean = false
}
