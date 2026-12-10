package app.ridegether.ridegether_v2.auto

import androidx.car.app.model.PaneTemplate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RideGetherCarFlowScreenTest {
    @Test
    fun `every non-active state renders a pane template`() {
        val snapshots =
            listOf(
                snapshot(runtimeStatus = "starting"),
                snapshot(runtimeStatus = "restoring"),
                snapshot(),
                snapshot(prepared = prepared(kind = "create", state = "carReady")),
                snapshot(prepared = prepared(kind = "join", state = "carReady")),
                snapshot(prepared = prepared(state = "executing")),
                snapshot(prepared = prepared(state = "retryableFailure", retryable = true)),
                snapshot(prepared = prepared(state = "expired")),
                snapshot(prepared = prepared(state = "invalidated")),
                snapshot(phoneSetupRequired = true),
                waitingSnapshot(role = "leader"),
                waitingSnapshot(role = "member"),
            )

        for (value in snapshots) {
            val view = CarFlowPresenter.present(value)
            val template =
                RideGetherCarTemplateFactory.build(view, onAction = {}, includeActions = false)
            assertEquals(PaneTemplate::class.java, template.javaClass)
        }
    }

    @Test
    fun `no ride offers direct Create and Join without a native mutation payload`() {
        val view = CarFlowPresenter.present(snapshot())

        assertEquals("RideGether", view.title)
        assertTrue(view.lines.contains("Create or join a ride"))
        assertEquals(
            listOf(CarFlowAction.SHOW_CREATE_PHONE, CarFlowAction.SHOW_JOIN_PHONE),
            view.actions,
        )
    }

    @Test
    fun `prepared create and join show safe summary and explicit actions`() {
        val create = CarFlowPresenter.present(snapshot(prepared = prepared(kind = "create")))
        val join = CarFlowPresenter.present(snapshot(prepared = prepared(kind = "join")))

        assertEquals(listOf(CarFlowAction.CONFIRM, CarFlowAction.CANCEL), create.actions)
        assertEquals("Origin to Destination", create.lines.first())
        assertEquals(listOf(CarFlowAction.CONFIRM, CarFlowAction.CANCEL), join.actions)
        assertEquals("ABCD-1234", join.lines.first())
    }

    @Test
    fun `expired Car Ready handoff removes stale confirmation actions`() {
        val value =
            snapshot(
                prepared = prepared(expiresAt = "2000-01-01T00:00:00.000Z"),
            )

        val view = CarFlowPresenter.present(value)

        assertEquals("Ride setup expired", view.title)
        assertTrue(view.actions.isEmpty())
        assertEquals(0L, CarFlowExpiry.delayMillis(value))
    }

    @Test
    fun `executing disables mutations and retryable failure resolves same UUID`() {
        val executing = CarFlowPresenter.present(snapshot(prepared = prepared(state = "executing")))
        val retryable =
            CarFlowPresenter.present(
                snapshot(prepared = prepared(state = "retryableFailure", retryable = true)),
            )
        val actions = CarFlowCommandFactory(newUuid = { error("must not allocate") })
        val retry = actions.commandFor(CarFlowAction.RETRY, snapshot(prepared = prepared(state = "retryableFailure", retryable = true)))

        assertTrue(executing.actions.isEmpty())
        assertEquals(listOf(CarFlowAction.RETRY), retryable.actions)
        assertEquals("123e4567-e89b-42d3-a456-426614174099", retry?.operationId)
        assertEquals("resolveOperation", retry?.type)
    }

    @Test
    fun `retryable runtime failure exposes a stable bootstrap retry`() {
        var generated = 0
        val value =
            snapshot(
                runtimeStatus = "error",
                availableActions = listOf("retryBootstrap"),
            )
        val view = CarFlowPresenter.present(value)
        val factory =
            CarFlowCommandFactory {
                generated++
                "123e4567-e89b-42d3-a456-426614174010"
            }

        val first = factory.commandFor(CarFlowAction.RETRY, value)
        val second = factory.commandFor(CarFlowAction.RETRY, value)

        assertEquals(listOf(CarFlowAction.RETRY), view.actions)
        assertEquals("retryBootstrap", first?.type)
        assertTrue(first?.payload?.isEmpty() == true)
        assertEquals(first?.operationId, second?.operationId)
        assertEquals(1, generated)
    }

    @Test
    fun `failed bootstrap retry keeps the runtime Retry action available`() {
        val value =
            snapshot(
                runtimeStatus = "error",
                availableActions = listOf("retryBootstrap"),
            )

        val view =
            CarFlowPresenter.present(
                value,
                localMessage = "Could not complete the ride operation. Retry when connected.",
            )

        assertEquals(listOf(CarFlowAction.RETRY), view.actions)
    }

    @Test
    fun `host repeats reuse one UUID per confirm and start operation`() {
        var generated = 0
        val factory =
            CarFlowCommandFactory {
                generated++
                "123e4567-e89b-42d3-a456-42661417400$generated"
            }
        val preparedSnapshot = snapshot(prepared = prepared())
        val waiting = waitingSnapshot(role = "leader")

        val firstConfirm = factory.commandFor(CarFlowAction.CONFIRM, preparedSnapshot)
        val secondConfirm = factory.commandFor(CarFlowAction.CONFIRM, preparedSnapshot)
        val firstStart = factory.commandFor(CarFlowAction.START, waiting)
        val secondStart = factory.commandFor(CarFlowAction.START, waiting)

        assertEquals(firstConfirm?.operationId, secondConfirm?.operationId)
        assertEquals(firstStart?.operationId, secondStart?.operationId)
        assertFalse(firstConfirm?.operationId == firstStart?.operationId)
        assertEquals(2, generated)
    }

    @Test
    fun `Start retry keeps its persisted UUID and carries no handoff fields`() {
        val factory = CarFlowCommandFactory(newUuid = { error("must not allocate") })
        val startRetry =
            snapshot(
                prepared =
                    prepared(
                        kind = "start",
                        state = "retryableFailure",
                        retryable = true,
                        handoffId = null,
                        draftRevision = null,
                        executionType = "start",
                    ),
            )

        val command = factory.commandFor(CarFlowAction.RETRY, startRetry)

        assertEquals("123e4567-e89b-42d3-a456-426614174099", command?.operationId)
        assertEquals("resolveOperation", command?.type)
        assertTrue(command?.payload?.isEmpty() == true)
    }

    @Test
    fun `phone setup and waiting roles expose only safe allowed actions`() {
        val blocked = CarFlowPresenter.present(snapshot(phoneSetupRequired = true))
        val leader = CarFlowPresenter.present(waitingSnapshot(role = "leader"))
        val rider = CarFlowPresenter.present(waitingSnapshot(role = "member"))

        assertTrue(blocked.lines.contains("Complete setup on phone"))
        assertTrue(blocked.actions.isEmpty())
        assertEquals(listOf(CarFlowAction.START, CarFlowAction.SHOW_WAITING_ACTIONS), leader.actions)
        assertTrue(rider.lines.contains("Waiting for the leader to start"))
        assertTrue(rider.actions.isEmpty())
    }

    @Test
    fun `waiting room summarizes the ordered waypoint itinerary`() {
        val view =
            CarFlowPresenter.present(
                waitingSnapshot(
                    role = "leader",
                    waypointNames = listOf("Fuel stop", "Rest stop", "Lunch"),
                ),
            )

        assertTrue(view.lines.contains("Stops: Fuel stop -> Rest stop -> Lunch"))
    }

    @Test
    fun `malformed or sensitive prepared projections are rejected`() {
        assertNull(
            NativeCarRuntimeSnapshot.parse(
                snapshotMap() + mapOf("preparedOperation" to mapOf("accessToken" to "hidden")),
            ),
        )
        assertNull(
            NativeCarRuntimeSnapshot.parse(
                snapshotMap() +
                    mapOf(
                        "preparedOperation" to
                            mapOf(
                                "handoffId" to "handoff-1",
                                "draftRevision" to "wrong",
                            ),
                    ),
            ),
        )
    }

    private fun snapshot(
        runtimeStatus: String = "ready",
        prepared: NativePreparedOperation? = null,
        phoneSetupRequired: Boolean = false,
        availableActions: List<String>? = null,
    ) =
        NativeCarRuntimeSnapshot(
            revision = 2,
            runtimeStatus = runtimeStatus,
            authStatus = "anonymous",
            rideStatus = "none",
            preparedOperation = prepared,
            phoneSetup = NativePhoneSetup(phoneSetupRequired, emptyList(), "Complete setup on phone"),
            availableActions =
                availableActions ?: when {
                    prepared?.state == "carReady" ->
                        listOf("confirmPreparedOperation", "cancelPreparedOperation")
                    prepared?.retryable == true -> listOf("resolveOperation")
                    else -> emptyList()
                },
        )

    private fun waitingSnapshot(role: String, waypointNames: List<String> = emptyList()) =
        NativeCarRuntimeSnapshot(
            revision = 3,
            runtimeStatus = "ready",
            authStatus = "anonymous",
            rideStatus = "waiting",
            ride =
                NativeRideState(
                    rideId = "ride-1",
                    joinCode = "ABCD-1234",
                    memberId = "member-1",
                    role = role,
                    rideStatus = "waiting",
                    originName = "Origin",
                    destinationName = "Destination",
                    activeRouteAvailable = true,
                    waypointNames = waypointNames,
                ),
            availableActions = if (role == "leader") listOf("startRide") else emptyList(),
        )

    private fun prepared(
        kind: String = "create",
        state: String = "carReady",
        retryable: Boolean = false,
        handoffId: String? = "handoff-1",
        draftRevision: Int? = 4,
        executionType: String? = null,
        expiresAt: String = "2099-09-30T10:15:00.000Z",
    ) =
        NativePreparedOperation(
            handoffId = handoffId,
            draftRevision = draftRevision,
            kind = kind,
            state = state,
            expiresAt = expiresAt,
            title = if (kind == "create") "Create ride" else "Join ride",
            primaryText = if (kind == "create") "Origin to Destination" else "ABCD-1234",
            secondaryText = "12 min",
            rideStatus = if (kind == "join") "active" else null,
            executionOperationId =
                if (state == "retryableFailure") "123e4567-e89b-42d3-a456-426614174099" else null,
            executionType = if (state == "retryableFailure") executionType ?: kind else null,
            executionStatus = if (state == "retryableFailure") state else null,
            errorCode = if (retryable) "network_unavailable" else null,
            retryable = retryable,
        )

    private fun snapshotMap(): Map<String, Any?> =
        mapOf(
                "protocolVersion" to 3,
            "revision" to 2L,
            "runtimeStatus" to "ready",
            "authStatus" to "anonymous",
            "rideStatus" to "none",
            "ride" to null,
            "operation" to null,
            "preparedOperation" to null,
            "phoneSetup" to
                mapOf(
                    "required" to false,
                    "reasons" to emptyList<String>(),
                    "message" to "Complete setup on phone",
                ),
            "availableActions" to emptyList<String>(),
        )
}
