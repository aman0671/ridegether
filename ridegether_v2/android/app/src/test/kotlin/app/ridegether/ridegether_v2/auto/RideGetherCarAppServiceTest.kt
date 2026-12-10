package app.ridegether.ridegether_v2.auto

import androidx.car.app.validation.HostValidator
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.w3c.dom.Element
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RideGetherCarAppServiceTest {
    @Test
    fun `Android ride links accept canonical and legacy paths on the trusted host`() {
        val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val manifest = factory.newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val androidNamespace = "http://schemas.android.com/apk/res/android"
        val filters = manifest.getElementsByTagName("intent-filter")
        val verifiedFilter = (0 until filters.length)
            .map { filters.item(it) as Element }
            .single { it.getAttributeNS(androidNamespace, "autoVerify") == "true" }
        val data = verifiedFilter.getElementsByTagName("data")
        val entries = (0 until data.length).map { data.item(it) as Element }
        assertTrue(entries.any {
            it.getAttributeNS(androidNamespace, "scheme") == "https" &&
                it.getAttributeNS(androidNamespace, "host") == "ridegether.netlify.app" &&
                it.getAttributeNS(androidNamespace, "path") == "/"
        })
        assertTrue(entries.any { it.getAttributeNS(androidNamespace, "pathPrefix") == "/ride/" })
    }

    @Test
    fun `app links plugin owns Android deep link routing`() {
        val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val manifest = factory.newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val androidNamespace = "http://schemas.android.com/apk/res/android"
        val activities = manifest.getElementsByTagName("activity")
        val activity = (0 until activities.length)
            .map { activities.item(it) as Element }
            .single { it.getAttributeNS(androidNamespace, "name") == ".MainActivity" }
        val metadata = activity.getElementsByTagName("meta-data")
        val deepLinkSetting = (0 until metadata.length)
            .map { metadata.item(it) as Element }
            .single { it.getAttributeNS(androidNamespace, "name") == "flutter_deeplinking_enabled" }
        assertEquals("false", deepLinkSetting.getAttributeNS(androidNamespace, "value"))
    }

    @Test
    fun `release excludes local authentication and ride state from backup and transfer`() {
        val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val manifest = factory.newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val application = manifest.getElementsByTagName("application").item(0) as Element
        val androidNamespace = "http://schemas.android.com/apk/res/android"
        assertEquals("false", application.getAttributeNS(androidNamespace, "allowBackup"))
        assertEquals("false", application.getAttributeNS(androidNamespace, "fullBackupContent"))
        assertEquals("@xml/data_extraction_rules", application.getAttributeNS(androidNamespace, "dataExtractionRules"))
        val rules = factory.newDocumentBuilder().parse(File("src/main/res/xml/data_extraction_rules.xml"))
        val domains = setOf("root", "file", "database", "sharedpref", "external", "device_root", "device_file", "device_database", "device_sharedpref")
        for (sectionName in listOf("cloud-backup", "device-transfer")) {
            val section = rules.getElementsByTagName(sectionName).item(0) as Element
            assertEquals(0, section.getElementsByTagName("include").length)
            val exclusions = section.getElementsByTagName("exclude")
            val excludedDomains = (0 until exclusions.length).map { index ->
                val exclusion = exclusions.item(index) as Element
                assertEquals(".", exclusion.getAttribute("path"))
                exclusion.getAttribute("domain")
            }.toSet()
            assertEquals(domains, excludedDomains)
        }
    }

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
    fun `action strip prioritizes SOS, ride options and mute on narrow hosts`() {
        val titles = RideGetherActionStripSpec.actions(navigationAudioMuted = false).map { it.title }
        assertEquals(listOf("SOS", "Options", "Mute", "Message"), titles)
    }

    @Test
    fun `the mute action title reflects the current muted state`() {
        val muted = RideGetherActionStripSpec.actions(navigationAudioMuted = true)
        assertEquals("Unmute", muted[2].title)
    }

    @Test
    fun `persistent navigation actions require car api level five`() {
        assertFalse(RideGetherActionStripSpec.supportsPersistentActions(4))
        assertTrue(RideGetherActionStripSpec.supportsPersistentActions(5))
    }

    @Test
    fun `ride options expose role appropriate route controls and navigation exit`() {
        assertEquals(
            listOf("Change route or destination", "Message", "End navigation"),
            RideGetherRideOptionsSpec.actions(true, false, true).map { it.title },
        )
        assertEquals(
            listOf("Suggest route or destination", "Message", "End navigation"),
            RideGetherRideOptionsSpec.actions(true, false, false).map { it.title },
        )
        assertEquals(
            listOf("Manage group stop", "Message", "End navigation"),
            RideGetherRideOptionsSpec.actions(false, true, true).map { it.title },
        )
    }

    @Test
    fun `host and app End navigation requests stop once through the same coordinator`() {
        var localStops = 0
        var hostEnds = 0
        var dispatches = 0
        var exits = 0
        val coordinator =
            RideGetherNavigationStopCoordinator(
                stopLocally = { localStops += 1 },
                notifyHostEnded = { hostEnds += 1 },
                dispatchEnd = { dispatches += 1 },
                exitCar = { exits += 1 },
            )

        assertTrue(coordinator.requestStop())
        assertFalse(coordinator.requestStop())
        assertEquals(1, localStops)
        assertEquals(1, hostEnds)
        assertEquals(1, dispatches)
        assertEquals(1, exits)
    }

    @Test
    fun `map controls provide pan zoom and route change actions for head units`() {
        assertEquals(
            listOf(
                RideGetherMapAction.PAN,
                RideGetherMapAction.ZOOM_OUT,
                RideGetherMapAction.ZOOM_IN,
                RideGetherMapAction.CHANGE_ROUTE,
            ),
            RideGetherMapActionStripSpec.actions(),
        )
    }

    @Test
    fun `non-leader navigation map has no route-change action`() {
        assertEquals(
            listOf(
                RideGetherMapAction.PAN,
                RideGetherMapAction.ZOOM_OUT,
                RideGetherMapAction.ZOOM_IN,
            ),
            RideGetherMapActionStripSpec.actions(showRouteChange = false),
        )
    }

    @Test
    fun `group stop action replaces route change and keeps host action limit`() {
        assertEquals(
            listOf(
                RideGetherMapAction.PAN,
                RideGetherMapAction.ZOOM_OUT,
                RideGetherMapAction.ZOOM_IN,
                RideGetherMapAction.GROUP_STOP,
            ),
            RideGetherMapActionStripSpec.actions(
                showRouteChange = true,
                showGroupStop = true,
            ),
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


