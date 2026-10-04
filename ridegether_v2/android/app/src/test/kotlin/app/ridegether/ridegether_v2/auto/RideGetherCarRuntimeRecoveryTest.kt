package app.ridegether.ridegether_v2.auto

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RideGetherCarRuntimeRecoveryTest {
    @Test
    fun `car cold start ensures engine before resolving bridge and fails safely`() {
        val events = mutableListOf<String>()
        val transport = RecoveryTransport()
        val readyBridge = CarRuntimeBridge(transport)
        val started =
            CarRuntimeColdStart(
                ensureEngine = { events += "engine" },
                resolveBridge = {
                    events += "bridge"
                    readyBridge
                },
            ).start()

        assertEquals(listOf("engine", "bridge"), events)
        assertTrue(started === readyBridge)

        val failed =
            CarRuntimeColdStart(
                ensureEngine = { error("engine failed") },
                resolveBridge = { error("must not resolve") },
            ).start()
        assertEquals("error", failed.latestSnapshot().runtimeStatus)
    }

    @Test
    fun `two car sessions share latest state and detach independently`() {
        val transport = RecoveryTransport()
        val bridge = CarRuntimeBridge(transport)
        val first = mutableListOf<Long>()
        val second = mutableListOf<Long>()
        val firstBinding = CarRuntimeSessionBinding(bridge) { first += it.revision }
        val secondBinding = CarRuntimeSessionBinding(bridge) { second += it.revision }

        firstBinding.attach()
        secondBinding.attach()
        transport.publish(snapshot(revision = 1, status = "restoring"))
        transport.publish(snapshot(revision = 2, status = "ready"))
        firstBinding.detach()
        transport.publish(snapshot(revision = 3, status = "ready"))

        assertEquals(listOf(0L, 1L, 2L), first)
        assertEquals(listOf(0L, 1L, 2L, 3L), second)
        assertEquals(2, transport.refreshCalls)
    }

    @Test
    fun `car cold start has no Activity-only operation path`() {
        val service =
            File("src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppService.kt")
                .readText()
        val session =
            File("src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarSession.kt")
                .readText()
        val combined = service + session

        assertTrue(service.contains("flutterEngineOwner.getOrCreate()"))
        assertTrue(service.contains("CarRuntimeBridge::current"))
        for (
            forbidden in
                listOf(
                    "MainActivity(",
                    "startActivity(",
                    "requestPermissions(",
                    "openExternal",
                    "showDialog(",
                    "backgroundLocationDisclosure",
                )
        ) {
            assertTrue("Headless startup must not invoke $forbidden", !combined.contains(forbidden))
        }
    }

    private fun snapshot(revision: Long, status: String): Map<String, Any?> =
        mapOf(
            "protocolVersion" to 2,
            "revision" to revision,
            "runtimeStatus" to status,
            "authStatus" to "authenticated",
            "rideStatus" to "none",
            "leaderStatus" to "notLeader",
            "phoneSetupStatus" to "ready",
            "availableActions" to emptyList<String>(),
        )
}

private class RecoveryTransport : CarRuntimeTransport {
    private var handler: ((Any?) -> Unit)? = null
    var refreshCalls = 0

    override fun setSnapshotHandler(handler: ((Any?) -> Unit)?) {
        this.handler = handler
    }

    override fun invoke(
        method: String,
        arguments: Map<String, Any?>,
        callback: (CarRuntimeCallResult) -> Unit,
    ) {
        if (method == "getSnapshot") refreshCalls++
        callback(CarRuntimeCallResult())
    }

    fun publish(value: Any?) {
        handler?.invoke(value)
    }
}
