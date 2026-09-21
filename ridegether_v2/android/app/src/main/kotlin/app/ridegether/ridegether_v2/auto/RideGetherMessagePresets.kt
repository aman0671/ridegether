package app.ridegether.ridegether_v2.auto

/** One driver-safe message preset row. Must mirror `rideMessagePresets` in ride_event.dart. */
data class RideGetherMessagePreset(val code: String, val label: String)

object RideGetherMessagePresets {
    /** Same order, codes, and labels as the phone's `rideMessagePresets` constant. */
    val all: List<RideGetherMessagePreset> =
        listOf(
            RideGetherMessagePreset("slow_down", "Slow down"),
            RideGetherMessagePreset("stopping", "I am stopping"),
            RideGetherMessagePreset("break_5", "Break — 5 minutes"),
            RideGetherMessagePreset("break_10", "Break — 10 minutes"),
            RideGetherMessagePreset("fuel_stop", "Fuel stop"),
            RideGetherMessagePreset("restroom_stop", "Restroom stop"),
            RideGetherMessagePreset("food_water", "Food/water stop"),
            RideGetherMessagePreset("mechanical_issue", "Mechanical issue"),
            RideGetherMessagePreset("all_good", "All good"),
            RideGetherMessagePreset("call_when_safe", "Call me when safe"),
        )
}

/** Pure rule shared with the phone's own custom-message field (120-character limit). */
object RideGetherVoiceReplyValidation {
    const val MAX_LENGTH = 120

    /** Trims, then rejects blank or over-limit transcripts by returning null. */
    fun sanitize(raw: CharSequence?): String? {
        val trimmed = raw?.toString()?.trim().orEmpty()
        return trimmed.takeIf { it.isNotEmpty() && it.length <= MAX_LENGTH }
    }
}
