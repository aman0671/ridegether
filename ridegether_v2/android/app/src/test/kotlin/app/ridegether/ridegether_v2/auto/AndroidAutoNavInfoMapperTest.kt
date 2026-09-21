package app.ridegether.ridegether_v2.auto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AndroidAutoNavInfoMapperTest {
    @Test
    fun `null NavInfo produces no routing info or travel estimate`() {
        assertNull(AndroidAutoNavInfoMapper.routingInfo(null))
        assertNull(AndroidAutoNavInfoMapper.travelEstimate(null))
    }

    @Test
    fun `no current step produces no routing info`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = false,
                maneuverText = "",
                distanceToStepMeters = 200,
                distanceToDestinationMeters = 5000,
                etaSeconds = 600,
            )
        assertNull(AndroidAutoNavInfoMapper.routingInfo(info))
    }

    @Test
    fun `current step maps the maneuver text and distance in metres below 1 km`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = true,
                maneuverText = "Turn right onto Main Street",
                distanceToStepMeters = 350,
                distanceToDestinationMeters = 5000,
                etaSeconds = 600,
            )
        val routing = AndroidAutoNavInfoMapper.routingInfo(info)
        assertEquals("Turn right onto Main Street", routing?.maneuverText)
        assertEquals(350L, routing?.distanceMeters)
        assertEquals(false, routing?.distanceIsKilometers)
    }

    @Test
    fun `distance at or above 1 km is shown in kilometres`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = true,
                maneuverText = "Continue straight",
                distanceToStepMeters = 1000,
                distanceToDestinationMeters = 7400,
                etaSeconds = 500,
            )
        assertEquals(true, AndroidAutoNavInfoMapper.routingInfo(info)?.distanceIsKilometers)
        assertEquals(true, AndroidAutoNavInfoMapper.travelEstimate(info)?.remainingDistanceIsKilometers)
    }

    @Test
    fun `a negative distance is treated as invalid`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = true,
                maneuverText = "Continue straight",
                distanceToStepMeters = -1,
                distanceToDestinationMeters = -1,
                etaSeconds = 500,
            )
        assertNull(AndroidAutoNavInfoMapper.routingInfo(info))
        assertNull(AndroidAutoNavInfoMapper.travelEstimate(info))
    }

    @Test
    fun `a missing eta produces no travel estimate`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = true,
                maneuverText = "Continue straight",
                distanceToStepMeters = 100,
                distanceToDestinationMeters = 5000,
                etaSeconds = null,
            )
        assertNull(AndroidAutoNavInfoMapper.travelEstimate(info))
    }

    @Test
    fun `remaining time to destination maps directly to the travel estimate`() {
        val info =
            RideGetherNavInfo(
                hasCurrentStep = true,
                maneuverText = "Continue straight",
                distanceToStepMeters = 100,
                distanceToDestinationMeters = 5000,
                etaSeconds = 480,
            )
        val estimate = AndroidAutoNavInfoMapper.travelEstimate(info)
        assertEquals(5000L, estimate?.remainingDistanceMeters)
        assertEquals(480L, estimate?.remainingTimeSeconds)
    }
}
