package app.ridegether.ridegether_v2.auto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CarRuntimeBridgeTest {
    @Test
    fun `observer immediately receives starting then only newer revisions`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val observed = mutableListOf<NativeCarRuntimeSnapshot>()
        bridge.addObserver(observed::add)

        assertSame(NativeCarRuntimeSnapshot.STARTING, observed.single())
        transport.snapshot(snapshot(2, "ready"))
        transport.snapshot(snapshot(1, "restoring"))
        transport.snapshot(snapshot(2, "error"))

        assertEquals(listOf(0L, 2L), observed.map { it.revision })
        assertEquals("ready", bridge.latestSnapshot().runtimeStatus)
    }

    @Test
    fun `removing one observer leaves other sessions attached`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val first = mutableListOf<Long>()
        val second = mutableListOf<Long>()
        val firstObserver: (NativeCarRuntimeSnapshot) -> Unit = { first += it.revision }
        val secondObserver: (NativeCarRuntimeSnapshot) -> Unit = { second += it.revision }
        bridge.addObserver(firstObserver)
        bridge.addObserver(secondObserver)

        bridge.removeObserver(firstObserver)
        transport.snapshot(snapshot(1, "ready"))

        assertEquals(listOf(0L), first)
        assertEquals(listOf(0L, 1L), second)
    }

    @Test
    fun `refresh and execute forward the approved protocol and unchanged UUID`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val operationId = "123e4567-e89b-42d3-a456-426614174000"

        bridge.refresh()
        bridge.execute(
            CarRuntimeAction(
                operationId,
                "confirmPreparedOperation",
                mapOf("handoffId" to "handoff-1", "draftRevision" to 3),
            ),
        ) {}

        assertEquals("getSnapshot", transport.calls[0].first)
        assertEquals(mapOf("protocolVersion" to 2), transport.calls[0].second)
        assertEquals("execute", transport.calls[1].first)
        assertEquals(operationId, transport.calls[1].second["operationId"])
        assertEquals("confirmPreparedOperation", transport.calls[1].second["type"])
    }

    @Test
    fun `malformed and sensitive snapshots never enter the native model`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)

        transport.snapshot(mapOf("protocolVersion" to 2, "revision" to "bad"))
        transport.snapshot(
            snapshot(2, "ready") + mapOf("accessToken" to "sensitive-value"),
        )

        assertSame(NativeCarRuntimeSnapshot.STARTING, bridge.latestSnapshot())
        assertNull(NativeCarRuntimeSnapshot.parse(mapOf("protocolVersion" to 3)))
    }

    @Test
    fun `invalid operation IDs and sensitive payloads fail before transport`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(CarRuntimeAction("bad", "createRide", emptyMap())) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174000",
                "joinRide",
                mapOf("password" to "never-forward"),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf("invalid_payload", "invalid_payload"), errors)
        assertTrue(transport.calls.isEmpty())
    }

    @Test
    fun `direct native Create and Join commands are rejected before transport`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174000",
                "createRide",
                emptyMap(),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174001",
                "joinRide",
                emptyMap(),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf("invalid_payload", "invalid_payload"), errors)
        assertTrue(transport.calls.isEmpty())
    }

    @Test
    fun `Dart semantic failures are surfaced to the car screen`() {
        val result = carRuntimeCallResult(
            mapOf(
                "protocolVersion" to 2,
                "success" to false,
                "errorCode" to "operation_failed",
                "retryable" to true,
            ),
        )

        assertEquals("operation_failed", result.errorCode)
    }

    @Test
    fun `Dart semantic success remains successful`() {
        val result = carRuntimeCallResult(
            mapOf(
                "protocolVersion" to 2,
                "success" to true,
                "errorCode" to null,
                "retryable" to false,
            ),
        )

        assertNull(result.errorCode)
    }

    @Test
    fun `native startup failure exposes a safe terminal error snapshot`() {
        val bridge = CarRuntimeBridge.unavailable()
        val observed = mutableListOf<NativeCarRuntimeSnapshot>()

        bridge.addObserver(observed::add)

        assertEquals("error", observed.single().runtimeStatus)
        assertEquals(emptyList<String>(), observed.single().values["availableActions"])
        assertTrue(observed.single().values.keys.none { it.contains("token", ignoreCase = true) })
    }

    private fun snapshot(revision: Long, status: String): Map<String, Any?> =
        mapOf(
            "protocolVersion" to 2,
            "revision" to revision,
            "runtimeStatus" to status,
            "authStatus" to "anonymous",
            "rideStatus" to "none",
        )
}

private class FakeTransport : CarRuntimeTransport {
    var handler: ((Any?) -> Unit)? = null
    val calls = mutableListOf<Pair<String, Map<String, Any?>>>()

    override fun setSnapshotHandler(handler: ((Any?) -> Unit)?) {
        this.handler = handler
    }

    override fun invoke(
        method: String,
        arguments: Map<String, Any?>,
        callback: (CarRuntimeCallResult) -> Unit,
    ) {
        calls += method to arguments
        callback(CarRuntimeCallResult(value = emptyMap()))
    }

    fun snapshot(value: Any?) {
        requireNotNull(handler)(value)
    }
}
