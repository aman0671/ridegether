package app.ridegether.ridegether_v2.auto

import android.os.Handler
import android.os.Looper
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import java.time.Instant
import java.util.UUID

internal enum class CarFlowAction {
    SHOW_CREATE_PHONE,
    SHOW_JOIN_PHONE,
    CONFIRM,
    CANCEL,
    RETRY,
    START,
    SHOW_WAITING_ACTIONS,
}

internal data class CarFlowView(
    val title: String,
    val lines: List<String>,
    val actions: List<CarFlowAction>,
    val loading: Boolean = false,
)

internal object CarFlowPresenter {
    fun present(
        snapshot: NativeCarRuntimeSnapshot,
        localMessage: String? = null,
        nowMillis: Long = System.currentTimeMillis(),
    ): CarFlowView {
        if (localMessage != null && snapshot.runtimeStatus != "error") {
            return CarFlowView("RideGether", listOf(localMessage), emptyList())
        }
        if (snapshot.runtimeStatus == "starting" ||
            snapshot.runtimeStatus == "restoring" ||
            snapshot.authStatus == "restoring"
        ) {
            return CarFlowView(
                title = "RideGether",
                lines = listOf("Restoring your ride"),
                actions = emptyList(),
                loading = true,
            )
        }
        if (snapshot.runtimeStatus == "error") {
            return CarFlowView(
                title = "RideGether",
                lines = listOf(localMessage ?: "RideGether is unavailable. Try again on your phone."),
                actions =
                    if ("retryBootstrap" in snapshot.availableActions) {
                        listOf(CarFlowAction.RETRY)
                    } else {
                        emptyList()
                    },
            )
        }
        if (snapshot.phoneSetup.required) {
            return CarFlowView(
                title = "RideGether",
                lines = listOf("Complete setup on phone"),
                actions = emptyList(),
            )
        }
        if (snapshot.rideStatus == "active") {
            return CarFlowView(
                title = "RideGether",
                lines = listOf("Opening active ride navigation"),
                actions = emptyList(),
                loading = true,
            )
        }
        if (snapshot.rideStatus == "waiting") return waiting(snapshot)
        snapshot.preparedOperation?.let {
            if (it.state == "carReady" && CarFlowExpiry.delayMillis(snapshot, nowMillis) == 0L) {
                return CarFlowView(
                    title = "Ride setup expired",
                    lines = listOf("Validate and send the ride again from your phone"),
                    actions = emptyList(),
                )
            }
            return prepared(snapshot, it)
        }
        if (snapshot.rideStatus == "ended") {
            return CarFlowView(
                title = "Ride ended",
                lines = listOf("Prepare another ride on your phone"),
                actions = listOf(CarFlowAction.SHOW_CREATE_PHONE, CarFlowAction.SHOW_JOIN_PHONE),
            )
        }
        return CarFlowView(
            title = "RideGether",
            lines = listOf("Create or join a ride"),
            actions = listOf(CarFlowAction.SHOW_CREATE_PHONE, CarFlowAction.SHOW_JOIN_PHONE),
        )
    }

    private fun prepared(
        snapshot: NativeCarRuntimeSnapshot,
        operation: NativePreparedOperation,
    ): CarFlowView {
        val lines =
            listOfNotNull(
                operation.primaryText,
                operation.secondaryText,
                operation.rideStatus?.let(::rideStatusLabel),
            )
        return when (operation.state) {
            "carReady" ->
                CarFlowView(
                    title = operation.title,
                    lines = lines,
                    actions =
                        listOfNotNull(
                            CarFlowAction.CONFIRM.takeIf {
                                "confirmPreparedOperation" in snapshot.availableActions
                            },
                            CarFlowAction.CANCEL.takeIf {
                                "cancelPreparedOperation" in snapshot.availableActions
                            },
                        ),
                )
            "executing" ->
                CarFlowView(
                    title = operation.title,
                    lines = listOf(executionLabel(operation.kind)),
                    actions = emptyList(),
                    loading = true,
                )
            "retryableFailure" ->
                CarFlowView(
                    title = "Ride setup interrupted",
                    lines = listOf(safeFailureMessage(operation.errorCode)),
                    actions =
                        if (operation.retryable && "resolveOperation" in snapshot.availableActions) {
                            listOf(CarFlowAction.RETRY)
                        } else {
                            emptyList()
                        },
                )
            "expired" ->
                CarFlowView(
                    title = "Ride setup expired",
                    lines = listOf("Validate and send the ride again from your phone"),
                    actions = emptyList(),
                )
            else ->
                CarFlowView(
                    title = "Ride setup unavailable",
                    lines = listOf("Validate and send the ride again from your phone"),
                    actions = emptyList(),
                )
        }
    }

    private fun waiting(snapshot: NativeCarRuntimeSnapshot): CarFlowView {
        val ride = snapshot.ride
            ?: return CarFlowView("Waiting room", listOf("Restoring ride details"), emptyList(), true)
        val leaderCanStart = ride.role == "leader" && "startRide" in snapshot.availableActions
        val stopNames = ride.waypointNames.take(3).joinToString(" -> ")
        val remainingStops = ride.waypointNames.size - 3
        val stopsLine = if (stopNames.isEmpty()) {
            null
        } else {
            "Stops: $stopNames" + if (remainingStops > 0) " +$remainingStops more" else ""
        }
        return CarFlowView(
            title = "Waiting room",
            lines =
                listOfNotNull(
                    "Ride code ${ride.joinCode}",
                    "${ride.originName} to ${ride.destinationName}",
                    stopsLine,
                    if (leaderCanStart) "Ready to start" else "Waiting for the leader to start",
                ),
            actions = listOfNotNull(
                CarFlowAction.START.takeIf { leaderCanStart },
                CarFlowAction.SHOW_WAITING_ACTIONS.takeIf { ride.role == "leader" },
            ),
        )
    }

    private fun executionLabel(kind: String): String =
        when (kind) {
            "create" -> "Creating ride"
            "join" -> "Joining ride"
            "start" -> "Starting ride"
            else -> "Restoring ride operation"
        }

    private fun rideStatusLabel(status: String): String =
        when (status) {
            "active" -> "Ride in progress"
            "waiting" -> "Ride waiting to start"
            else -> "Ride status unavailable"
        }
}

internal object CarFlowExpiry {
    fun delayMillis(
        snapshot: NativeCarRuntimeSnapshot,
        nowMillis: Long = System.currentTimeMillis(),
    ): Long? {
        val operation = snapshot.preparedOperation ?: return null
        if (operation.state != "carReady") return null
        val expiresAt = operation.expiresAt ?: return 0L
        val expiryMillis = runCatching { Instant.parse(expiresAt).toEpochMilli() }.getOrNull() ?: return 0L
        return (expiryMillis - nowMillis).coerceAtLeast(0L)
    }
}

internal object RideGetherCarTemplateFactory {
    fun build(
        view: CarFlowView,
        onAction: (CarFlowAction) -> Unit,
        includeActions: Boolean = true,
    ): PaneTemplate {
        val pane = Pane.Builder()
        if (view.loading) {
            pane.setLoading(true)
        } else {
            view.lines.take(4).forEach { line ->
                pane.addRow(Row.Builder().setTitle(line).build())
            }
            if (includeActions) view.actions.take(2).forEach { action ->
                val builder =
                    Action.Builder()
                        .setTitle(action.label)
                        .setOnClickListener { onAction(action) }
                pane.addAction(
                    builder.build(),
                )
            }
        }
        @Suppress("DEPRECATION")
        return PaneTemplate.Builder(pane.build()).setTitle(view.title).build()
    }

    private val CarFlowAction.label: String
        get() =
            when (this) {
                CarFlowAction.SHOW_CREATE_PHONE -> "Create Ride"
                CarFlowAction.SHOW_JOIN_PHONE -> "Join Ride"
                CarFlowAction.CONFIRM -> "Confirm"
                CarFlowAction.CANCEL -> "Cancel"
                CarFlowAction.RETRY -> "Retry"
                CarFlowAction.START -> "Start Ride"
                CarFlowAction.SHOW_WAITING_ACTIONS -> "Ride Options"
            }
}

internal class CarFlowCommandFactory(
    private val newUuid: () -> String = { UUID.randomUUID().toString() },
) {
    private val commands = mutableMapOf<String, CarRuntimeAction>()

    fun commandFor(
        action: CarFlowAction,
        snapshot: NativeCarRuntimeSnapshot,
    ): CarRuntimeAction? {
        val prepared = snapshot.preparedOperation
        return when (action) {
            CarFlowAction.SHOW_CREATE_PHONE,
            CarFlowAction.SHOW_JOIN_PHONE,
            CarFlowAction.SHOW_WAITING_ACTIONS,
            -> null
            CarFlowAction.CONFIRM -> {
                val handoffId = prepared?.handoffId ?: return null
                val revision = prepared.draftRevision ?: return null
                stable(
                    "confirm:$handoffId:$revision",
                    "confirmPreparedOperation",
                    mapOf("handoffId" to handoffId, "draftRevision" to revision),
                )
            }
            CarFlowAction.CANCEL -> {
                val handoffId = prepared?.handoffId ?: return null
                val revision = prepared.draftRevision ?: return null
                stable(
                    "cancel:$handoffId:$revision",
                    "cancelPreparedOperation",
                    mapOf("handoffId" to handoffId, "draftRevision" to revision),
                )
            }
            CarFlowAction.RETRY -> {
                if (prepared == null && "retryBootstrap" in snapshot.availableActions) {
                    return stable("retryBootstrap", "retryBootstrap", emptyMap())
                }
                val operationId = prepared?.executionOperationId ?: return null
                val payload =
                    if (prepared.executionType == "start") {
                        emptyMap()
                    } else {
                        val handoffId = prepared.handoffId ?: return null
                        val revision = prepared.draftRevision ?: return null
                        mapOf("handoffId" to handoffId, "draftRevision" to revision)
                    }
                CarRuntimeAction(operationId, "resolveOperation", payload)
            }
            CarFlowAction.START -> {
                val rideId = snapshot.ride?.rideId ?: return null
                stable("start:$rideId", "startRide", mapOf("rideId" to rideId))
            }
        }
    }

    private fun stable(
        key: String,
        type: String,
        payload: Map<String, Any?>,
    ): CarRuntimeAction = commands.getOrPut(key) { CarRuntimeAction(newUuid(), type, payload) }
}

class RideGetherCarFlowScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
) : Screen(carContext) {
    private val commandFactory = CarFlowCommandFactory()
    private val expiryHandler = Handler(Looper.getMainLooper())
    private val expiryInvalidation = Runnable { invalidate() }
    private var snapshot = runtimeBridge.latestSnapshot()
    private var localMessage: String? = null

    init {
        scheduleExpiryInvalidation()
    }

    fun onSnapshot(next: NativeCarRuntimeSnapshot) {
        snapshot = next
        if (next.preparedOperation != null || next.rideStatus != "none") localMessage = null
        scheduleExpiryInvalidation()
        invalidate()
    }

    override fun onGetTemplate(): Template =
        RideGetherCarTemplateFactory.build(CarFlowPresenter.present(snapshot, localMessage), ::act)

    private fun act(action: CarFlowAction) {
        when (action) {
            CarFlowAction.SHOW_CREATE_PHONE -> {
                screenManager.push(
                    RideGetherCarDestinationSearchScreen(
                        carContext,
                        runtimeBridge,
                        isOriginSearch = true,
                    ),
                )
            }
            CarFlowAction.SHOW_JOIN_PHONE -> {
                if (snapshot.hasProfileDisplayName) {
                    screenManager.push(RideGetherCarJoinCodeScreen(carContext, runtimeBridge, null))
                } else {
                    screenManager.push(
                        RideGetherCarDisplayNameScreen(carContext) { displayName ->
                            screenManager.push(
                                RideGetherCarJoinCodeScreen(carContext, runtimeBridge, displayName),
                            )
                        },
                    )
                }
            }
            CarFlowAction.SHOW_WAITING_ACTIONS -> screenManager.push(RideGetherCarWaitingOptionsScreen(carContext, runtimeBridge))
            else -> dispatch(action)
        }
    }

    private fun dispatch(action: CarFlowAction) {
        if (action == CarFlowAction.CONFIRM && CarFlowExpiry.delayMillis(snapshot) == 0L) {
            localMessage = "Ride setup expired. Validate and send it again from your phone."
            invalidate()
            return
        }
        val command = commandFactory.commandFor(action, snapshot) ?: return
        runtimeBridge.execute(command) { result ->
            expiryHandler.post {
                localMessage = result.errorCode?.let(::safeFailureMessage)
                runtimeBridge.refresh()
                invalidate()
            }
        }
    }

    private fun scheduleExpiryInvalidation() {
        expiryHandler.removeCallbacks(expiryInvalidation)
        val delay = CarFlowExpiry.delayMillis(snapshot) ?: return
        if (delay > 0L) expiryHandler.postDelayed(expiryInvalidation, delay)
    }
}

private fun safeFailureMessage(code: String?): String =
    when (code) {
        "expired" -> "Ride setup expired. Validate and send it again from your phone."
        "invalidated", "operation_not_found", "ride_not_found", "ride_ended" ->
            "Ride setup is no longer valid. Check the ride on your phone."
        "phone_setup_required" -> "Complete setup on phone"
        "operation_id_conflict" -> "Ride setup changed. Prepare it again on your phone."
        "route_invalid", "route_unavailable" -> "Route unavailable. Choose another route on your phone."
        "invalid_code" -> "Ride code is no longer valid. Check it on your phone."
        else -> "Could not complete the ride operation. Retry when connected."
    }
