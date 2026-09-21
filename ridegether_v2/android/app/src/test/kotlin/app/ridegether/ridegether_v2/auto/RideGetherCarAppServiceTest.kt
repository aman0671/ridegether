package app.ridegether.ridegether_v2.auto

import androidx.car.app.validation.HostValidator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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


