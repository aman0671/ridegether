package app.ridegether.ridegether_v2.auto

/** Minimal turn-by-turn snapshot the mapper needs, extracted from the Navigation SDK's `NavInfo`. */
data class RideGetherNavInfo(
    val hasCurrentStep: Boolean,
    val maneuverText: String,
    val distanceToStepMeters: Long?,
    val distanceToDestinationMeters: Long?,
    val etaSeconds: Long?,
)

data class CarRoutingInfo(
    val maneuverText: String,
    val distanceMeters: Long,
    val distanceIsKilometers: Boolean,
)

data class CarTravelEstimate(
    val remainingDistanceMeters: Long,
    val remainingDistanceIsKilometers: Boolean,
    val remainingTimeSeconds: Long,
)

/** Pure mapping from [RideGetherNavInfo] to the driver-safe values shown on the car template. */
object AndroidAutoNavInfoMapper {
    private const val KILOMETER_THRESHOLD_M = 1000L

    /** Null when there is no current step or the distance is missing/invalid. */
    fun routingInfo(info: RideGetherNavInfo?): CarRoutingInfo? {
        if (info == null || !info.hasCurrentStep) return null
        val distance = info.distanceToStepMeters ?: return null
        if (distance < 0) return null
        return CarRoutingInfo(
            maneuverText = info.maneuverText,
            distanceMeters = distance,
            distanceIsKilometers = distance >= KILOMETER_THRESHOLD_M,
        )
    }

    /** Null when the remaining distance or ETA is missing/invalid. */
    fun travelEstimate(info: RideGetherNavInfo?): CarTravelEstimate? {
        if (info == null) return null
        val distance = info.distanceToDestinationMeters ?: return null
        val eta = info.etaSeconds ?: return null
        if (distance < 0 || eta < 0) return null
        return CarTravelEstimate(
            remainingDistanceMeters = distance,
            remainingDistanceIsKilometers = distance >= KILOMETER_THRESHOLD_M,
            remainingTimeSeconds = eta,
        )
    }
}
