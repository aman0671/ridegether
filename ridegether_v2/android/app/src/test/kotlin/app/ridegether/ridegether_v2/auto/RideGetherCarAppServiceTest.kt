package app.ridegether.ridegether_v2.auto

import androidx.car.app.validation.HostValidator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RideGetherCarAppServiceTest {
    @Test
    fun `debug builds allow all hosts for local testing`() {
        assertSame(
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR,
            RideGetherCarAppService.hostValidatorOrNull(debuggable = true),
        )
    }

    @Test
    fun `release builds defer to the resource-backed sample allowlist, not allow-all`() {
        assertNull(RideGetherCarAppService.hostValidatorOrNull(debuggable = false))
    }

    @Test
    fun `action strip is SOS, Message, mute toggle, then End navigation in that order`() {
        val titles = RideGetherActionStripSpec.actions(navigationAudioMuted = false).map { it.title }
        assertEquals(listOf("SOS", "Message", "Mute", "End navigation"), titles)
    }

    @Test
    fun `the mute action title reflects the current muted state`() {
        val muted = RideGetherActionStripSpec.actions(navigationAudioMuted = true)
        assertEquals("Unmute", muted[2].title)
    }

    @Test
    fun `host and app End navigation requests stop once through the same coordinator`() {
        var localStops = 0
        var hostEnds = 0
        var dispatches = 0
        val coordinator =
            RideGetherNavigationStopCoordinator(
                stopLocally = { localStops += 1 },
                notifyHostEnded = { hostEnds += 1 },
                dispatchEnd = { dispatches += 1 },
            )

        assertTrue(coordinator.requestStop())
        assertFalse(coordinator.requestStop())
        assertEquals(1, localStops)
        assertEquals(1, hostEnds)
        assertEquals(1, dispatches)
    }

    @Test
    fun `map controls provide pan and explicit zoom for non-touch head units`() {
        assertEquals(
            listOf(
                RideGetherMapAction.PAN,
                RideGetherMapAction.ZOOM_OUT,
                RideGetherMapAction.ZOOM_IN,
            ),
            RideGetherMapActionStripSpec.actions,
        )
    }

    @Test
    fun `incoming ride message uses a visible five-second navigation alert`() {
        val alert =
            requireNotNull(
                RideGetherNavigationScreen.buildMessageAlert(
                mapOf(
                    "eventId" to "message-1",
                    "sender" to "Priya",
                    "text" to "Slow down",
                )
                )
            )

        assertEquals(5_000L, alert.durationMillis)
        assertEquals("Priya", alert.title.toString())
        assertEquals("Slow down", alert.subtitle.toString())
    }

    @Test
    fun `a newer ride message replaces the currently visible alert`() {
        val first =
            requireNotNull(
                RideGetherNavigationScreen.buildMessageAlert(
                    mapOf("eventId" to "message-1", "sender" to "Priya", "text" to "First")
                )
            )
        val second =
            requireNotNull(
                RideGetherNavigationScreen.buildMessageAlert(
                    mapOf("eventId" to "message-2", "sender" to "Sam", "text" to "Second")
                )
            )

        assertNotEquals(first.id, second.id)
        assertEquals(5_000L, second.durationMillis)
    }

    @Test
    fun `SOS alert rendering ignores volatile age labels but reacts to state changes`() {
        val initial =
            mapOf<String, Any?>(
                "eventId" to "sos-1",
                "senderName" to "Rider",
                "isOwn" to false,
                "acknowledged" to false,
                "pendingSync" to false,
                "locationLabel" to "Location 1 seconds ago",
                "routeLabel" to "4500 m, 500 seconds - calculated 0 min ago",
                "syncError" to null,
            )
        val aged =
            initial +
                mapOf(
                    "locationLabel" to "Location 9 seconds ago",
                    "routeLabel" to "4500 m, 500 seconds - calculated 1 min ago",
                )

        assertEquals(
            RideGetherNavigationScreen.sosAlertRenderKey(initial),
            RideGetherNavigationScreen.sosAlertRenderKey(aged),
        )
        assert(
            RideGetherNavigationScreen.sosAlertRenderKey(initial) !=
                RideGetherNavigationScreen.sosAlertRenderKey(aged + ("acknowledged" to true))
        )
        assert(
            RideGetherNavigationScreen.sosAlertRenderKey(initial) !=
                RideGetherNavigationScreen.sosAlertRenderKey(aged + ("eventId" to "sos-2"))
        )
    }

    @Test
    fun `message presets match the phone's ten presets in the same order`() {
        val codes = RideGetherMessagePresets.all.map { it.code }
        assertEquals(
            listOf(
                "slow_down",
                "stopping",
                "break_5",
                "break_10",
                "fuel_stop",
                "restroom_stop",
                "food_water",
                "mechanical_issue",
                "all_good",
                "call_when_safe",
            ),
            codes,
        )
        assertEquals("Slow down", RideGetherMessagePresets.all.first().label)
        assertEquals("Call me when safe", RideGetherMessagePresets.all.last().label)
    }

    @Test
    fun `voice reply text is trimmed and blank transcripts are rejected`() {
        assertEquals("Hello there", RideGetherVoiceReplyValidation.sanitize("  Hello there  "))
        assertNull(RideGetherVoiceReplyValidation.sanitize(""))
        assertNull(RideGetherVoiceReplyValidation.sanitize("   "))
        assertNull(RideGetherVoiceReplyValidation.sanitize(null))
    }

    @Test
    fun `voice reply text over 120 characters is rejected, exactly 120 is accepted`() {
        val atLimit = "a".repeat(120)
        val overLimit = "a".repeat(121)
        assertEquals(atLimit, RideGetherVoiceReplyValidation.sanitize(atLimit))
        assertNull(RideGetherVoiceReplyValidation.sanitize(overLimit))
    }
}


