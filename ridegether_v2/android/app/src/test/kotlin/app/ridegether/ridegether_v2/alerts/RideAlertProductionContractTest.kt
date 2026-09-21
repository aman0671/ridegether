package app.ridegether.ridegether_v2.alerts

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.*
import org.junit.Test

/** Framework glue checks; behavioral state-machine tests run without Android stubs. */
class RideAlertProductionContractTest {
    private fun source(path: String) = File("src/main/$path").readText()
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
    @Test fun `show rider goes directly to activity and carries ride identity`() {
        val service = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt")
        val receiver = source("kotlin/app/ridegether/ridegether_v2/alerts/RideAlertActionReceiver.kt")
        assertTrue(service.contains("PendingIntent.getActivity("))
        assertTrue(service.contains("EXTRA_RIDE_ID, store.rideId"))
        assertFalse(receiver.contains("context.startActivity("))
    }
    @Test fun `voice reply has complete car messaging contract`() {
        val prompt = source("kotlin/app/ridegether/ridegether_v2/auto/RideGetherVoiceReplyPrompt.kt")
        for (token in listOf("MessagingStyle", "SEMANTIC_ACTION_REPLY", "SEMANTIC_ACTION_MARK_AS_READ", "setShowsUserInterface(false)")) {
            assertTrue("Missing $token", prompt.contains(token))
        }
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
