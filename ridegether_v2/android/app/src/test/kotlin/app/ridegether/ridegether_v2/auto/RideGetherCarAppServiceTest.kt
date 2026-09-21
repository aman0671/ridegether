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
}


