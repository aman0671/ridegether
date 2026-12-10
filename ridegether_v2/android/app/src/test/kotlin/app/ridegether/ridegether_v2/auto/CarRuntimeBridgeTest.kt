package app.ridegether.ridegether_v2.auto

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CarRuntimeBridgeTest {
    @Test
    fun `join QR request contains no caller supplied ride identity or coordinates`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        bridge.execute(CarRuntimeAction.create("getJoinQr", emptyMap())) { errors += it.errorCode }
        bridge.execute(CarRuntimeAction.create("getJoinQr", mapOf("joinCode" to "ABCD1234"))) { errors += it.errorCode }
        bridge.execute(CarRuntimeAction.create("getJoinQr", mapOf("latitude" to 1.0, "longitude" to 2.0))) { errors += it.errorCode }
        assertEquals(listOf(null, "invalid_payload", "invalid_payload"), errors)
        assertEquals(1, transport.calls.size)
    }

    @Test
    fun `join QR request carries no client supplied identity or coordinates`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        bridge.execute(CarRuntimeAction.create("getJoinQr", emptyMap())) { errors += it.errorCode }
        bridge.execute(CarRuntimeAction.create("getJoinQr", mapOf("joinCode" to "ABCD1234"))) { errors += it.errorCode }
        assertEquals(listOf(null, "invalid_payload"), errors)
        assertEquals(1, transport.calls.size)
    }

    @Test
    fun `stop plans accept bounded metadata and reject type dwell and authority injection`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val valid = mapOf("action" to "plan", "stopIndex" to 0, "routeVersion" to 1, "category" to "fuel", "dwellS" to 300, "notes" to "Pump 2")
        val errors = mutableListOf<String?>()
        for (payload in listOf(valid, valid + ("category" to "sos"), valid + ("dwellS" to -1), valid + ("dwellS" to 7201), valid + ("notes" to "x".repeat(161)), valid + ("latitude" to 12.0))) {
            bridge.execute(CarRuntimeAction.create("previewWaitingRouteEdit", payload)) { errors += it.errorCode }
        }
        assertEquals(listOf(null, "invalid_payload", "invalid_payload", "invalid_payload", "invalid_payload", "invalid_payload"), errors)
        assertEquals(1, transport.calls.size)
    }

    @Test
    fun `proposal commands accept bounded identifiers but reject coordinates and role injection`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        for ((type, payload) in listOf(
            "searchProposalPlaces" to mapOf("query" to "Cafe", "kind" to "along_route_stop"),
            "listRouteProposals" to mapOf("page" to 0),
            "previewRouteProposal" to mapOf("proposalId" to "80000000-0000-4000-8000-000000000005"),
            "resolveRouteProposal" to mapOf("proposalId" to "80000000-0000-4000-8000-000000000005", "resolution" to "reject"),
            "proposeRoute" to mapOf("selectionId" to "selected-place"),
            "approveRouteProposal" to mapOf("selectionId" to "selected-route"),
            "proposeRoute" to mapOf("latitude" to 1.0, "longitude" to 2.0),
            "listRouteProposals" to mapOf("page" to 5),
            "resolveRouteProposal" to mapOf("proposalId" to "80000000-0000-4000-8000-000000000005", "resolution" to "approve"),
        )) bridge.execute(CarRuntimeAction.create(type, payload)) { errors += it.errorCode }
        assertEquals(listOf(null, null, null, null, null, null, "invalid_payload", "invalid_payload", "invalid_payload"), errors)
        assertEquals(6, transport.calls.size)
    }

    @Test
    fun `waiting stop commands carry bounded queries indices and opaque selections`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        for ((type, payload) in listOf(
            "searchWaitingStopPlaces" to mapOf("query" to "Fuel"),
            "previewWaitingStop" to mapOf("selectionId" to "stop-selection"),
            "previewWaitingRouteEdit" to mapOf("action" to "moveUp", "stopIndex" to 1, "routeVersion" to 1),
            "selectWaitingRoute" to mapOf("selectionId" to "route-selection"),
            "previewWaitingRouteEdit" to mapOf("action" to "remove", "stopIndex" to 8, "routeVersion" to 1),
            "previewWaitingRouteEdit" to mapOf("action" to "start", "stopIndex" to 0, "routeVersion" to 1),
            "previewWaitingStop" to mapOf("latitude" to 12.0, "longitude" to 77.0),
        )) {
            bridge.execute(CarRuntimeAction.create(type, payload)) { errors += it.errorCode }
        }
        assertEquals(listOf(null, null, null, null, "invalid_payload", "invalid_payload", "invalid_payload"), errors)
        assertEquals(4, transport.calls.size)
    }

    @Test
    fun `active stop plan edits allow only bounded metadata or a versioned removal`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val validPlan = mapOf("action" to "plan", "stopIndex" to 1, "routeVersion" to 4, "category" to "rest", "dwellS" to 600, "notes" to "Meet at exit")
        val errors = mutableListOf<String?>()
        for (payload in listOf(
            mapOf("action" to "remove", "stopIndex" to 1, "routeVersion" to 4),
            validPlan,
            validPlan + ("dwellS" to 7201),
            validPlan + ("category" to "sos"),
            validPlan + ("latitude" to 12.0),
        )) bridge.execute(CarRuntimeAction.create("previewActiveStopPlanEdit", payload)) { errors += it.errorCode }
        assertEquals(listOf(null, null, "invalid_payload", "invalid_payload", "invalid_payload"), errors)
        assertEquals(2, transport.calls.size)
    }

    @Test
    fun `along route stop commands accept only queries and opaque selection IDs`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        bridge.execute(CarRuntimeAction.create("searchAlongRoutePlaces", mapOf("query" to "fuel"))) { errors += it.errorCode }
        bridge.execute(CarRuntimeAction.create("previewActiveRouteForStop", mapOf("selectionId" to "stop-selection"))) { errors += it.errorCode }
        bridge.execute(CarRuntimeAction.create("previewActiveRouteForStop", mapOf("lat" to 12.0, "lng" to 77.0))) { errors += it.errorCode }
        assertEquals(listOf(null, null, "invalid_payload"), errors)
        assertEquals(2, transport.calls.size)
    }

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
        assertEquals(mapOf("protocolVersion" to 3), transport.calls[0].second)
        assertEquals("execute", transport.calls[1].first)
        assertEquals(operationId, transport.calls[1].second["operationId"])
        assertEquals("confirmPreparedOperation", transport.calls[1].second["type"])
    }

    @Test
    fun `malformed and sensitive snapshots never enter the native model`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)

        transport.snapshot(mapOf("protocolVersion" to 3, "revision" to "bad"))
        transport.snapshot(
            snapshot(2, "ready") + mapOf("accessToken" to "sensitive-value"),
        )

        assertSame(NativeCarRuntimeSnapshot.STARTING, bridge.latestSnapshot())
        assertNull(NativeCarRuntimeSnapshot.parse(mapOf("protocolVersion" to 3)))
    }

    @Test
    fun `route progress summary is parsed and malformed counts fail closed`() {
        val valid = snapshot(1, "ready") + mapOf(
            "rideStatus" to "active",
            "ride" to mapOf(
                "rideId" to "ride-1",
                "joinCode" to "ABCD-1234",
                "memberId" to "member-1",
                "role" to "leader",
                "rideStatus" to "active",
                "originName" to "Origin",
                "destinationName" to "Destination",
                "activeRouteAvailable" to true,
                "routePoints" to listOf(listOf(1.0, 2.0), listOf(3.0, 4.0)),
                "waypointNames" to listOf("Fuel", "Rest"),
                "waypointPlans" to listOf("", "Rest - Wait 5 min - ETA +12 min after departure - Meet here"),
                "waypointMetadata" to listOf(mapOf("category" to "other", "dwellS" to 0, "notes" to ""), mapOf("category" to "rest", "dwellS" to 300, "notes" to "Meet here", "etaS" to 720)),
                "currentDwellS" to 300,
                "minimumDepartureAt" to "2026-12-06T00:05:00Z",
                "routeVersion" to 3,
                "nextStopIndex" to 1,
                "routeProgressStatus" to "waiting",
                "currentMemberArrived" to true,
                "arrivedMemberCount" to 2,
                "memberCount" to 3,
            ),
        )

        val ride = requireNotNull(NativeCarRuntimeSnapshot.parse(valid)?.ride)
        assertEquals(3, ride.routeVersion)
        assertEquals(1, ride.nextStopIndex)
        assertEquals("waiting", ride.routeProgressStatus)
        assertTrue(ride.currentMemberArrived)
        assertEquals(2, ride.arrivedMemberCount)
        assertEquals(3, ride.memberCount)
        assertEquals(2, ride.routePoints.size)
        assertEquals(720, ride.waypointMetadata[1].etaS)
        assertEquals(1.0, ride.routePoints.first().latitude, 0.00001)
        assertEquals(4.0, ride.routePoints.last().longitude, 0.00001)
        assertEquals(300, ride.currentDwellS)
        assertEquals("2026-12-06T00:05:00Z", ride.minimumDepartureAt)
        assertEquals(NativeStopPlan("rest", 300, "Meet here", 720), ride.waypointMetadata[1])
        for ((key, value) in listOf("currentDwellS" to -1, "currentDwellS" to 300.5, "minimumDepartureAt" to "bad", "waypointMetadata" to listOf(mapOf("category" to "sos", "dwellS" to 0, "notes" to "")), "waypointMetadata" to listOf(mapOf("category" to "rest", "dwellS" to 0, "notes" to "", "etaS" to 604801)))) {
            assertNull(NativeCarRuntimeSnapshot.parse(valid + mapOf("ride" to (valid["ride"] as Map<*, *>).toMutableMap().apply { put(key, value) })))
        }
        assertNull(
            NativeCarRuntimeSnapshot.parse(
                valid + mapOf(
                    "ride" to (valid["ride"] as Map<*, *>).toMutableMap().apply {
                        put("arrivedMemberCount", 4)
                    },
                ),
            ),
        )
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
    fun `native search and Join preview commands enforce bounded inputs`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174000",
                "searchPlaces",
                mapOf("query" to "Mountain View"),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174001",
                "previewJoin",
                mapOf("code" to "ABCD1234", "displayName" to "Rider"),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174002",
                "previewJoin",
                mapOf("code" to "ABCD-1234", "displayName" to "Rider"),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf(null, null, "invalid_payload"), errors)
        assertEquals(2, transport.calls.size)
    }

    @Test
    fun `native origin selection accepts only a bounded place selection`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174010",
                "selectOrigin",
                mapOf("selectionId" to "origin-selection"),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174011",
                "selectOrigin",
                mapOf("placeId" to "untrusted-place"),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf(null, "invalid_payload"), errors)
        assertEquals(1, transport.calls.size)
        assertEquals("selectOrigin", transport.calls.single().second["type"])
    }

    @Test
    fun `profile availability is projected and Join can request the private profile name`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        transport.snapshot(snapshot(2, "ready") + mapOf("hasProfileDisplayName" to true))
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174007",
                "previewJoin",
                mapOf("code" to "ABCD1234", "displayName" to null),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174008",
                "selectRoute",
                mapOf("selectionId" to "route-selection", "displayName" to null),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174009",
                "previewJoin",
                mapOf("code" to "ABCD1234", "displayName" to ""),
            ),
        ) { errors += it.errorCode }

        assertTrue(bridge.latestSnapshot().hasProfileDisplayName)
        assertEquals(listOf(null, null, "invalid_payload"), errors)
        assertEquals(2, transport.calls.size)
        assertNull(NativeCarRuntimeSnapshot.parse(snapshot(3, "ready") + mapOf("hasProfileDisplayName" to "yes")))
    }

    @Test
    fun `user search text is not mistaken for credential material`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174003",
                "searchPlaces",
                mapOf("query" to "Secret Garden"),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf(null), errors)
        assertEquals(1, transport.calls.size)
    }

    @Test
    fun `active route commands accept only safe selection inputs`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()

        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174004",
                "previewActiveRoute",
                emptyMap(),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174005",
                "replaceActiveRoute",
                mapOf("selectionId" to "route-selection"),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174006",
                "replaceActiveRoute",
                mapOf("routeToken" to "untrusted"),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf(null, null, "invalid_payload"), errors)
        assertEquals(2, transport.calls.size)
    }

    @Test
    fun `stop actions require bounded version and index payloads`() {
        val transport = FakeTransport()
        val bridge = CarRuntimeBridge(transport)
        val errors = mutableListOf<String?>()
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174341",
                "updateRouteProgress",
                mapOf("action" to "resume", "routeVersion" to 3, "stopIndex" to 1),
            ),
        ) { errors += it.errorCode }
        bridge.execute(
            CarRuntimeAction(
                "123e4567-e89b-42d3-a456-426614174342",
                "updateRouteProgress",
                mapOf("action" to "arrive", "routeVersion" to 3, "stopIndex" to 1),
            ),
        ) { errors += it.errorCode }

        assertEquals(listOf(null, "invalid_payload"), errors)
        assertEquals(1, transport.calls.size)
    }

    @Test
    fun `Dart semantic failures are surfaced to the car screen`() {
        val result = carRuntimeCallResult(
            mapOf(
                "protocolVersion" to 3,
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
                "protocolVersion" to 3,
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
            "protocolVersion" to 3,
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
