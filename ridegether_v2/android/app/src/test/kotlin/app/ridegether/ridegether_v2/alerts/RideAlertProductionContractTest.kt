package app.ridegether.ridegether_v2.alerts

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.*
import org.junit.Test

/** Framework glue checks; behavioral state-machine tests run without Android stubs. */
class RideAlertProductionContractTest {
    private fun source(path: String) = File("src/main/$path").readText()
    @Test fun `foreground gate waits until the phone is visible and supports cancellation`() {
        val gate = RideAlertForegroundGate()
        var calls = 0
        val cancelled: () -> Unit = { calls += 100 }
        assertTrue(gate.whenVisible { calls += 1 })
        assertTrue(gate.whenVisible(cancelled))
        assertTrue(gate.cancel(cancelled))
        assertEquals(0, calls)
        gate.markVisible()
        assertEquals(1, calls)
        assertFalse(gate.whenVisible { calls += 1 })
        assertEquals(2, calls)
        gate.markHidden()
        assertTrue(gate.whenVisible { calls += 1 })
        gate.markVisible()
        assertEquals(3, calls)
    }
    @Test fun `car minimum is application metadata and supports alerts`() {
        val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val nodes = doc.getElementsByTagName("meta-data")
        val minimum = (0 until nodes.length).map { nodes.item(it) }.single {
            it.attributes.getNamedItem("android:name").nodeValue == "androidx.car.app.minCarApiLevel"
        }
        assertEquals("application", minimum.parentNode.nodeName)
        assertTrue(minimum.attributes.getNamedItem("android:value").nodeValue.toInt() >= 5)
    }
    @Test fun `pending acknowledgement uses checked durable writes`() {
        val store = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertStore.kt")
        assertFalse("apply is asynchronous", store.contains(".apply()"))
        assertTrue(store.contains("commit()"))
        assertTrue(store.contains("check("))
    }
    @Test fun `ride recovery identity can be saved before location permission`() {
        val bridge = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt")
        assertTrue(bridge.contains("\"prepareRideRecovery\" ->"))
        assertTrue(bridge.contains("store.rideId = rideId"))
        assertTrue(bridge.contains("store.memberId = memberId"))
    }
    @Test fun `show rider goes directly to activity and carries ride identity`() {
        val service = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt")
        val receiver = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertActionReceiver.kt")
        assertTrue(service.contains("PendingIntent.getActivity("))
        assertTrue(service.contains("EXTRA_RIDE_ID, store.rideId"))
        assertFalse(receiver.contains("context.startActivity("))
    }
    @Test fun `SOS sender actions never show or acknowledge the sender`() {
        val service = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt")
        val car = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        assertTrue(service.contains("if (presentation.isOwn)"))
        assertTrue(service.contains("if (!presentation.isOwn && !presentation.acknowledged)"))
        assertTrue(car.contains("if (!isOwn)"))
        assertTrue(car.contains("if (!isOwn && !acknowledged)"))
    }
    @Test fun `voice reply has complete car messaging contract`() {
        val prompt = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherVoiceReplyPrompt.kt")
        for (token in listOf("MessagingStyle", "SEMANTIC_ACTION_REPLY", "SEMANTIC_ACTION_MARK_AS_READ", "setShowsUserInterface(false)")) {
            assertTrue("Missing $token", prompt.contains(token))
        }
    }
    @Test fun `message screen exposes the standard car back action`() {
        val screen = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherMessageScreen.kt")
        assertTrue(screen.contains("setStartHeaderAction(Action.BACK)"))
    }
    @Test fun `car message screen receives history and keeps send actions separate`() {
        val navigation = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        val screen = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherMessageScreen.kt")
        assertTrue(navigation.contains("\"syncMessages\""))
        assertTrue(navigation.contains("messageHistory"))
        assertTrue(screen.contains("Send message"))
        assertTrue(screen.contains("message.sender"))
        assertTrue(screen.contains("message.text"))
    }
    @Test fun `instant car messages use one replacing five second host alert`() {
        val navigation = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        assertTrue(navigation.contains(".showAlert(alert)"))
        assertTrue(navigation.contains("MESSAGE_ALERT_DURATION_MILLIS = 5_000L"))
        assertTrue(navigation.contains("messageAlertId(eventId)"))
    }
    @Test fun `car audio toggle controls the native navigator without requiring Flutter`() {
        val screen = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        assertTrue(screen.contains("private var navigationAudioMuted = true"))
        assertTrue(screen.contains("setAudioGuidanceSettings("))
        assertTrue(screen.contains("navigationAudioMuted = muted"))
        assertFalse(screen.contains("GoogleMapsNavigatorHolder.getNavigator() ?: return"))
        assertTrue(screen.contains("R.drawable.ic_navigation_audio_muted"))
        assertTrue(screen.contains("R.drawable.ic_navigation_audio_on"))
        assertFalse(screen.contains("android.R.drawable.ic_lock_silent_mode"))
        assertTrue(screen.contains("\"type\" to \"setNavigationAudioMuted\""))
        assertTrue(screen.contains("\"muted\" to muted"))
        assertTrue(
            Regex(
                "\\\"navigationAudioState\\\" -> \\{[\\s\\S]*?" +
                    "applyNavigationAudio\\(navigator, navigationAudioMuted\\)",
            ).containsMatchIn(screen),
        )
    }
    @Test fun `car end navigation stops the native navigator before notifying Flutter`() {
        val screen = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        assertTrue(screen.contains("private var navigationEnded = false"))
        assertTrue(screen.contains("if (navigationEnded) return@Observer"))
        assertTrue(screen.contains("navigationEnded = true"))
        assertTrue(screen.contains("runCatching { GoogleMapsNavigatorHolder.getNavigator()?.stopGuidance() }"))
        assertTrue(screen.contains("dispatch(mapOf(\"type\" to \"endNavigation\"))"))
    }
    @Test fun `message chime has focus and resource cleanup`() {
        val service = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt")
        for (token in listOf("R.raw.ride_message_chime", "requestAudioFocus", "abandonAudioFocus", "setOnErrorListener", "setOnCompletionListener")) {
            assertTrue("Missing $token", service.contains(token))
        }
    }
    @Test fun `sticky restart restores stored presentations and reconciles alarms`() {
        val service = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt")
        assertTrue(service.contains("restorePresentations()"))
        assertTrue(service.contains("null, ACTION_START ->"))
    }
    @Test fun `car screen owns a balanced turn by turn update registration`() {
        val screen = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt")
        assertTrue(screen.contains("registerTurnByTurnService("))
        assertTrue(screen.contains("unregisterTurnByTurnService()"))
        assertTrue(screen.contains("addInitializationCallback"))
    }
    @Test fun `foreground start is guarded by visibility and location permission`() {
        val bridge = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt")
        assertTrue(bridge.contains("RideAlertForegroundReadiness.activityVisible"))
        assertTrue(bridge.contains("ACCESS_FINE_LOCATION"))
        assertTrue(bridge.contains("locationGranted"))
    }
}
