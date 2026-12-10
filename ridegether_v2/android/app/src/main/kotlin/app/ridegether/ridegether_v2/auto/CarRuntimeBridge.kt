package app.ridegether.ridegether_v2.auto

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import com.google.android.gms.maps.model.LatLng
import java.util.UUID

private const val CAR_RUNTIME_PROTOCOL_VERSION = 3

data class NativeStopPlan(val category: String = "other", val dwellS: Int = 0, val notes: String = "", val etaS: Int? = null)

data class NativeRideState(
    val rideId: String,
    val joinCode: String,
    val memberId: String,
    val role: String,
    val rideStatus: String,
    val originName: String,
    val destinationName: String,
    val activeRouteAvailable: Boolean,
    val routePoints: List<LatLng> = emptyList(),
    val waypointNames: List<String> = emptyList(),
    val routeVersion: Int? = null,
    val nextStopIndex: Int? = null,
    val routeProgressStatus: String? = null,
    val currentMemberArrived: Boolean = false,
    val arrivedMemberCount: Int = 0,
    val memberCount: Int = 0,
    val waypointPlans: List<String> = emptyList(),
    val currentDwellS: Int = 0,
    val minimumDepartureAt: String? = null,
    val waypointMetadata: List<NativeStopPlan> = emptyList(),
)

data class NativePhoneSetup(
    val required: Boolean,
    val reasons: List<String>,
    val message: String,
) {
    companion object {
        val READY = NativePhoneSetup(false, emptyList(), "Complete setup on phone")
    }
}

data class NativePreparedOperation(
    val handoffId: String?,
    val draftRevision: Int?,
    val kind: String,
    val state: String,
    val expiresAt: String?,
    val title: String,
    val primaryText: String,
    val secondaryText: String?,
    val rideStatus: String?,
    val executionOperationId: String?,
    val executionType: String?,
    val executionStatus: String?,
    val errorCode: String?,
    val retryable: Boolean,
)

data class NativeCarRuntimeSnapshot(
    val revision: Long,
    val runtimeStatus: String,
    val values: Map<String, Any?> = emptyMap(),
    val authStatus: String = "restoring",
    val rideStatus: String = "none",
    val ride: NativeRideState? = null,
    val preparedOperation: NativePreparedOperation? = null,
    val phoneSetup: NativePhoneSetup = NativePhoneSetup.READY,
    val hasProfileDisplayName: Boolean = false,
    val availableActions: List<String> = emptyList(),
) {
    companion object {
        val STARTING =
            NativeCarRuntimeSnapshot(
                revision = 0,
                runtimeStatus = "starting",
                values =
                    mapOf(
                        "protocolVersion" to CAR_RUNTIME_PROTOCOL_VERSION,
                        "revision" to 0L,
                        "runtimeStatus" to "starting",
                    ),
            )

        val ERROR =
            NativeCarRuntimeSnapshot(
                revision = 1,
                runtimeStatus = "error",
                authStatus = "error",
                values =
                    mapOf(
                        "protocolVersion" to CAR_RUNTIME_PROTOCOL_VERSION,
                        "revision" to 1L,
                        "runtimeStatus" to "error",
                        "authStatus" to "error",
                        "rideStatus" to "none",
                        "availableActions" to emptyList<String>(),
                    ),
            )

        fun parse(value: Any?): NativeCarRuntimeSnapshot? {
            val raw = value as? Map<*, *> ?: return null
            if (containsSensitiveMaterial(raw)) return null
            if ((raw["protocolVersion"] as? Number)?.toInt() != CAR_RUNTIME_PROTOCOL_VERSION) return null
            val revision = (raw["revision"] as? Number)?.toLong() ?: return null
            val runtimeStatus = raw["runtimeStatus"] as? String ?: return null
            val authStatus = raw["authStatus"] as? String ?: "restoring"
            val rideStatus = raw["rideStatus"] as? String ?: "none"
            val profileNameAvailable = raw["hasProfileDisplayName"]
            if (profileNameAvailable != null && profileNameAvailable !is Boolean) return null
            val normalized = raw.stringMap() ?: return null
            val ride = raw["ride"]?.let(::parseRide) ?: run {
                if (raw["ride"] != null) return null
                null
            }
            val prepared = raw["preparedOperation"]?.let(::parsePrepared) ?: run {
                if (raw["preparedOperation"] != null) return null
                null
            }
            val phoneSetupValue = raw["phoneSetup"]
            val phoneSetup =
                if (phoneSetupValue == null) {
                    NativePhoneSetup.READY
                } else {
                    parsePhoneSetup(phoneSetupValue) ?: return null
                }
            val actions =
                when (val candidate = raw["availableActions"]) {
                    null -> emptyList()
                    is List<*> -> candidate.map { it as? String ?: return null }
                    else -> return null
                }
            return NativeCarRuntimeSnapshot(
                revision = revision,
                runtimeStatus = runtimeStatus,
                values = normalized,
                authStatus = authStatus,
                rideStatus = rideStatus,
                ride = ride,
                preparedOperation = prepared,
                phoneSetup = phoneSetup,
                hasProfileDisplayName = profileNameAvailable ?: false,
                availableActions = actions,
            )
        }

        private fun parseRide(value: Any?): NativeRideState? {
            val raw = value as? Map<*, *> ?: return null
            val waypointNames =
                when (val candidate = raw["waypointNames"]) {
                    null -> emptyList()
                    is List<*> -> candidate.map { it as? String ?: return null }
                    else -> return null
                }
            val plans = when (val candidate = raw["waypointPlans"]) {
                null -> emptyList()
                is List<*> -> {
                    if (candidate.size > 8 || candidate.size != waypointNames.size) return null
                    candidate.map { (it as? String)?.takeIf { text -> text.length <= 220 } ?: return null }
                }
                else -> return null
            }
            val metadata = when (val candidate = raw["waypointMetadata"]) {
                null -> emptyList()
                is List<*> -> {
                    if (candidate.size > 8 || candidate.size != waypointNames.size) return null
                    candidate.map { value ->
                        val plan = value as? Map<*, *> ?: return null
                        if (!plan.keys.containsAll(setOf("category", "dwellS", "notes")) || plan.keys.any { it !in setOf("category", "dwellS", "notes", "etaS") }) return null
                        val category = plan["category"] as? String ?: return null
                        val seconds = plan["dwellS"] as? Int ?: return null
                        val notes = plan["notes"] as? String ?: return null
                        val eta = plan["etaS"]
                        if (plan.containsKey("etaS") && eta !is Int) return null
                        if (category !in setOf("fuel", "food", "rest", "meetup", "sightseeing", "other") || seconds !in 0..7200 || notes.length > 160 || (eta as? Int)?.let { it !in 0..604800 } == true) return null
                        NativeStopPlan(category, seconds, notes, eta as? Int)
                    }
                }
                else -> return null
            }
            val dwell = raw["currentDwellS"] ?: 0
            if (dwell !is Int || dwell !in 0..7200) return null
            val departure = raw["minimumDepartureAt"]
            if (departure != null && (departure !is String || runCatching { java.time.Instant.parse(departure) }.isFailure)) return null
            val routePoints =
                when (val candidate = raw["routePoints"]) {
                    null -> emptyList()
                    is List<*> -> {
                        if (candidate.size > 513) return null
                        candidate.map { rawPoint ->
                            val point = rawPoint as? List<*> ?: return null
                            if (point.size != 2) return null
                            val latitude = (point[0] as? Number)?.toDouble() ?: return null
                            val longitude = (point[1] as? Number)?.toDouble() ?: return null
                            if (!latitude.isFinite() || latitude !in -90.0..90.0 ||
                                !longitude.isFinite() || longitude !in -180.0..180.0
                            ) return null
                            LatLng(latitude, longitude)
                        }
                    }
                    else -> return null
                }
            val routeVersion = (raw["routeVersion"] as? Number)?.toInt()
            val nextStopIndex = (raw["nextStopIndex"] as? Number)?.toInt()
            val routeProgressStatus = raw["routeProgressStatus"] as? String
            val currentMemberArrived = raw["currentMemberArrived"] as? Boolean ?: false
            val arrivedMemberCount = (raw["arrivedMemberCount"] as? Number)?.toInt() ?: 0
            val memberCount = (raw["memberCount"] as? Number)?.toInt() ?: 0
            if ((routeVersion != null && routeVersion < 1) ||
                (nextStopIndex != null && nextStopIndex < 0) ||
                (routeProgressStatus != null && routeProgressStatus !in setOf("enRoute", "waiting")) ||
                arrivedMemberCount < 0 || memberCount < 0 || arrivedMemberCount > memberCount
            ) return null
            return NativeRideState(
                rideId = raw.string("rideId") ?: return null,
                joinCode = raw.string("joinCode") ?: return null,
                memberId = raw.string("memberId") ?: return null,
                role = raw.string("role") ?: return null,
                rideStatus = raw.string("rideStatus") ?: return null,
                originName = raw.string("originName") ?: return null,
                destinationName = raw.string("destinationName") ?: return null,
                activeRouteAvailable = raw["activeRouteAvailable"] as? Boolean ?: return null,
                routePoints = routePoints,
                waypointNames = waypointNames,
                routeVersion = routeVersion,
                nextStopIndex = nextStopIndex,
                routeProgressStatus = routeProgressStatus,
                currentMemberArrived = currentMemberArrived,
                arrivedMemberCount = arrivedMemberCount,
                memberCount = memberCount,
                waypointPlans = plans,
                currentDwellS = dwell,
                minimumDepartureAt = departure,
                waypointMetadata = metadata,
            )
        }

        private fun parsePhoneSetup(value: Any?): NativePhoneSetup? {
            val raw = value as? Map<*, *> ?: return null
            val reasons =
                (raw["reasons"] as? List<*>)?.map { it as? String ?: return null } ?: return null
            return NativePhoneSetup(
                required = raw["required"] as? Boolean ?: return null,
                reasons = reasons,
                message = raw.string("message") ?: "Complete setup on phone",
            )
        }

        private fun parsePrepared(value: Any?): NativePreparedOperation? {
            val raw = value as? Map<*, *> ?: return null
            val summary = raw["summary"] as? Map<*, *> ?: return null
            val execution = raw["execution"] as? Map<*, *>
            if (raw["execution"] != null && execution == null) return null
            if (!raw.containsKey("handoffId") ||
                !raw.containsKey("draftRevision") ||
                !raw.containsKey("expiresAt") ||
                !raw.containsKey("errorCode") ||
                !summary.containsKey("secondaryText") ||
                !summary.containsKey("rideStatus")
            ) {
                return null
            }
            val handoffValue = raw["handoffId"]
            val revisionValue = raw["draftRevision"]
            val expiryValue = raw["expiresAt"]
            val secondaryValue = summary["secondaryText"]
            val rideStatusValue = summary["rideStatus"]
            val errorValue = raw["errorCode"]
            if (handoffValue != null && handoffValue !is String) return null
            if (revisionValue != null && revisionValue !is Number) return null
            if (expiryValue != null && expiryValue !is String) return null
            if (secondaryValue != null && secondaryValue !is String) return null
            if (rideStatusValue != null && rideStatusValue !is String) return null
            if (errorValue != null && errorValue !is String) return null
            val handoffId = handoffValue
            val draftRevision = revisionValue?.toInt()
            val expiresAt = expiryValue
            val secondaryText = secondaryValue
            val summaryRideStatus = rideStatusValue
            val errorCode = errorValue
            return NativePreparedOperation(
                handoffId = handoffId,
                draftRevision = draftRevision,
                kind = raw.string("kind") ?: return null,
                state = raw.string("state") ?: return null,
                expiresAt = expiresAt,
                title = summary.string("title") ?: return null,
                primaryText = summary.string("primaryText") ?: return null,
                secondaryText = secondaryText,
                rideStatus = summaryRideStatus,
                executionOperationId = execution?.string("operationId"),
                executionType = execution?.string("type"),
                executionStatus = execution?.string("status"),
                errorCode = errorCode,
                retryable = raw["retryable"] as? Boolean ?: return null,
            ).takeIf {
                execution == null ||
                    (
                        it.executionOperationId != null &&
                            it.executionType != null &&
                            it.executionStatus != null
                    )
            }
        }
    }
}

data class CarRuntimeAction(
    val operationId: String,
    val type: String,
    val payload: Map<String, Any?>,
) {
    companion object {
        fun create(type: String, payload: Map<String, Any?>): CarRuntimeAction =
            CarRuntimeAction(UUID.randomUUID().toString(), type, payload)
    }
}

data class CarRuntimeCallResult(
    val value: Map<String, Any?>? = null,
    val errorCode: String? = null,
)

internal interface CarRuntimeTransport {
    fun setSnapshotHandler(handler: ((Any?) -> Unit)?)

    fun invoke(method: String, arguments: Map<String, Any?>, callback: (CarRuntimeCallResult) -> Unit)
}

private class MethodChannelCarRuntimeTransport(messenger: BinaryMessenger) : CarRuntimeTransport {
    private val commandChannel = MethodChannel(messenger, CarRuntimeBridge.COMMAND_CHANNEL_NAME)
    private val stateChannel = MethodChannel(messenger, CarRuntimeBridge.STATE_CHANNEL_NAME)

    override fun setSnapshotHandler(handler: ((Any?) -> Unit)?) {
        stateChannel.setMethodCallHandler(
            if (handler == null) {
                null
            } else {
                MethodChannel.MethodCallHandler { call, result ->
                    if (call.method == "snapshotChanged") {
                        handler(call.arguments)
                        result.success(null)
                    } else {
                        result.notImplemented()
                    }
                }
            },
        )
    }

    override fun invoke(
        method: String,
        arguments: Map<String, Any?>,
        callback: (CarRuntimeCallResult) -> Unit,
    ) {
        commandChannel.invokeMethod(
            method,
            arguments,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val callResult = carRuntimeCallResult(result)
                    callback(callResult)
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    callback(CarRuntimeCallResult(errorCode = errorCode))
                }

                override fun notImplemented() {
                    callback(CarRuntimeCallResult(errorCode = "runtime_unavailable"))
                }
            },
        )
    }
}

internal fun carRuntimeCallResult(result: Any?): CarRuntimeCallResult {
    val value =
        (result as? Map<*, *>)?.entries?.associate { (key, item) ->
            (key as? String ?: return@associate "" to null) to item
        }?.filterKeys { it.isNotEmpty() }
    val errorCode =
        if (value?.get("success") == false) {
            value["errorCode"] as? String ?: "operation_failed"
        } else {
            null
        }
    return CarRuntimeCallResult(value = value, errorCode = errorCode)
}

class CarRuntimeBridge internal constructor(
    private val transport: CarRuntimeTransport,
    initialSnapshot: NativeCarRuntimeSnapshot = NativeCarRuntimeSnapshot.STARTING,
) {
    private val observers = linkedSetOf<(NativeCarRuntimeSnapshot) -> Unit>()
    @Volatile private var lastSnapshot = initialSnapshot

    init {
        transport.setSnapshotHandler(::acceptSnapshot)
    }

    fun latestSnapshot(): NativeCarRuntimeSnapshot = lastSnapshot

    @Synchronized
    fun addObserver(observer: (NativeCarRuntimeSnapshot) -> Unit) {
        observers += observer
        observer(lastSnapshot)
    }

    @Synchronized
    fun removeObserver(observer: (NativeCarRuntimeSnapshot) -> Unit) {
        observers -= observer
    }

    fun refresh(callback: (CarRuntimeCallResult) -> Unit = {}) {
        transport.invoke("getSnapshot", mapOf("protocolVersion" to CAR_RUNTIME_PROTOCOL_VERSION)) { result ->
            result.value?.let(::acceptSnapshot)
            callback(result)
        }
    }

    fun execute(action: CarRuntimeAction, callback: (CarRuntimeCallResult) -> Unit) {
        val validUuid = runCatching { UUID.fromString(action.operationId) }.isSuccess
        val containsSensitiveMaterial = containsSensitiveMaterial(action.payload)
        val approved = isApprovedAction(action)
        if (!validUuid || containsSensitiveMaterial || !approved) {
            callback(CarRuntimeCallResult(errorCode = "invalid_payload"))
            return
        }
        transport.invoke(
            "execute",
            mapOf(
                "protocolVersion" to CAR_RUNTIME_PROTOCOL_VERSION,
                "operationId" to action.operationId,
                "type" to action.type,
                "payload" to action.payload,
            ),
            callback,
        )
    }

    @Synchronized
    private fun acceptSnapshot(value: Any?) {
        val parsed = NativeCarRuntimeSnapshot.parse(value) ?: return
        if (parsed.revision <= lastSnapshot.revision) return
        lastSnapshot = parsed
        observers.toList().forEach { it(parsed) }
    }

    companion object {
        const val PROTOCOL_VERSION = CAR_RUNTIME_PROTOCOL_VERSION
        const val COMMAND_CHANNEL_NAME = "app.ridegether.mobile/car_runtime_commands"
        const val STATE_CHANNEL_NAME = "app.ridegether.mobile/car_runtime_state"

        @Volatile private var instance: CarRuntimeBridge? = null
        @Volatile private var installedMessenger: BinaryMessenger? = null
        private val unavailableBridge by lazy {
            CarRuntimeBridge(UnavailableCarRuntimeTransport(), NativeCarRuntimeSnapshot.ERROR)
        }

        fun current(): CarRuntimeBridge? = instance

        fun unavailable(): CarRuntimeBridge = unavailableBridge

        @Synchronized
        fun install(messenger: BinaryMessenger): CarRuntimeBridge {
            if (messenger === installedMessenger) return requireNotNull(instance)
            return CarRuntimeBridge(MethodChannelCarRuntimeTransport(messenger)).also { bridge ->
                installedMessenger = messenger
                instance = bridge
            }
        }
    }
}

private class UnavailableCarRuntimeTransport : CarRuntimeTransport {
    override fun setSnapshotHandler(handler: ((Any?) -> Unit)?) = Unit

    override fun invoke(
        method: String,
        arguments: Map<String, Any?>,
        callback: (CarRuntimeCallResult) -> Unit,
    ) {
        callback(CarRuntimeCallResult(errorCode = "runtime_unavailable"))
    }
}

private fun isApprovedAction(action: CarRuntimeAction): Boolean {
    if (action.type == "resolveOperation" && action.payload.isEmpty()) return true
    val expectedKeys =
        when (action.type) {
            "retryBootstrap" -> emptySet()
            "confirmPreparedOperation", "cancelPreparedOperation", "resolveOperation" ->
                setOf("handoffId", "draftRevision")
            "startRide" -> setOf("rideId")
            "searchPlaces" -> setOf("query")
            "recentDestinations" -> emptySet()
            "getJoinQr" -> emptySet()
            "selectOrigin" -> setOf("selectionId")
            "selectDestination" -> setOf("selectionId")
            "selectRoute" -> setOf("selectionId", "displayName")
            "previewJoin" -> setOf("code", "displayName")
            "searchActiveRoutePlaces", "searchAlongRoutePlaces" -> setOf("query")
            "searchWaitingStopPlaces" -> setOf("query")
            "searchProposalPlaces" -> setOf("query", "kind")
            "proposeRoute", "approveRouteProposal" -> setOf("selectionId")
            "listRouteProposals" -> setOf("page")
            "previewRouteProposal" -> setOf("proposalId")
            "resolveRouteProposal" -> setOf("proposalId", "resolution")
            "previewWaitingStop", "selectWaitingRoute" -> setOf("selectionId")
            "previewWaitingRouteEdit" -> if (action.payload["action"] == "plan") setOf("action", "stopIndex", "routeVersion", "category", "dwellS", "notes") else setOf("action", "stopIndex", "routeVersion")
            "previewActiveRoute" -> emptySet()
            "previewActiveRouteForDestination", "previewActiveRouteForStop" -> setOf("selectionId")
            "previewActiveStopPlanEdit" -> if (action.payload["action"] == "plan") setOf("action", "stopIndex", "routeVersion", "category", "dwellS", "notes") else setOf("action", "stopIndex", "routeVersion")
            "replaceActiveRoute" -> setOf("selectionId")
            "updateRouteProgress" -> setOf("action", "routeVersion", "stopIndex")
            else -> return false
        }
    if (action.payload.keys != expectedKeys) return false
    return when (action.type) {
        "retryBootstrap", "recentDestinations", "getJoinQr" -> true
        "previewActiveRoute" -> true
        "startRide" -> (action.payload["rideId"] as? String)?.isNotBlank() == true
        "searchPlaces" ->
            (action.payload["query"] as? String)?.trim()?.let {
                it.isNotEmpty() && it.length <= 100
            } == true
        "searchActiveRoutePlaces", "searchAlongRoutePlaces", "searchWaitingStopPlaces" ->
            (action.payload["query"] as? String)?.trim()?.let {
                it.isNotEmpty() && it.length <= 100
            } == true
        "replaceActiveRoute" -> isValidSelectionId(action.payload["selectionId"])
        "proposeRoute", "approveRouteProposal" -> isValidSelectionId(action.payload["selectionId"])
        "searchProposalPlaces" -> (action.payload["query"] as? String)?.trim()?.let { it.isNotEmpty() && it.length <= 100 } == true && action.payload["kind"] in setOf("destination", "along_route_stop")
        "listRouteProposals" -> (action.payload["page"] as? Int)?.let { it in 0..4 } == true
        "previewRouteProposal", "resolveRouteProposal" ->
            (action.payload["proposalId"] as? String)?.matches(Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")) == true &&
                (action.type != "resolveRouteProposal" || action.payload["resolution"] in setOf("reject", "cancel"))
        "previewWaitingStop", "selectWaitingRoute" -> isValidSelectionId(action.payload["selectionId"])
        "previewWaitingRouteEdit" -> {
            val index = action.payload["stopIndex"] as? Int
            val version = action.payload["routeVersion"] as? Int
            val planValid = action.payload["action"] != "plan" ||
                (action.payload["category"] in setOf("fuel", "food", "rest", "meetup", "sightseeing", "other") &&
                (action.payload["dwellS"] as? Int)?.let { it in 0..7200 } == true &&
                (action.payload["notes"] as? String)?.let { it.length <= 160 } == true)
            action.payload["action"] in setOf("moveUp", "moveDown", "remove", "plan") && index != null && index in 0..7 && version != null && version > 0 && planValid
        }
        "previewActiveStopPlanEdit" -> {
            val index = action.payload["stopIndex"] as? Int
            val version = action.payload["routeVersion"] as? Int
            val planValid = action.payload["action"] != "plan" ||
                (action.payload["category"] in setOf("fuel", "food", "rest", "meetup", "sightseeing", "other") &&
                (action.payload["dwellS"] as? Int)?.let { it in 0..7200 } == true &&
                (action.payload["notes"] as? String)?.let { it.length <= 160 } == true)
            action.payload["action"] in setOf("remove", "plan") && index != null && index in 0..7 && version != null && version > 0 && planValid
        }
        "updateRouteProgress" -> {
            val progressAction = action.payload["action"] as? String
            val routeVersion = action.payload["routeVersion"] as? Number
            val stopIndex = action.payload["stopIndex"] as? Number
            progressAction in setOf("resume", "skip") &&
                routeVersion != null && routeVersion.toInt() >= 1 &&
                stopIndex != null && stopIndex.toInt() >= 0
        }
        "previewActiveRouteForDestination", "previewActiveRouteForStop" ->
            isValidSelectionId(action.payload["selectionId"])
        "selectOrigin", "selectDestination" -> isValidSelectionId(action.payload["selectionId"])
        "selectRoute" ->
            isValidSelectionId(action.payload["selectionId"]) &&
                isValidDisplayName(action.payload["displayName"])
        "previewJoin" ->
            (action.payload["code"] as? String)?.matches(Regex("^[A-Z0-9]{8}$")) == true &&
                isValidDisplayName(action.payload["displayName"])
        else ->
            (action.payload["handoffId"] as? String)?.isNotBlank() == true &&
                action.payload["draftRevision"] is Int
    }
}

private fun isValidSelectionId(value: Any?): Boolean =
    (value as? String)?.let { it.isNotEmpty() && it.length <= 64 } == true

private fun isValidDisplayName(value: Any?): Boolean =
    value == null || (value as? String)?.let {
        it.isNotBlank() && it.trim().length <= 32 && it.none(Char::isISOControl)
    } == true

private fun Map<*, *>.stringMap(): Map<String, Any?>? {
    val result = mutableMapOf<String, Any?>()
    for ((key, value) in entries) result[key as? String ?: return null] = value
    return result
}

private fun Map<*, *>.string(key: String): String? = this[key] as? String

private val forbiddenFragments =
    listOf("token", "authorization", "session", "password", "secret", "credential", "bearer ")
private val userInputFields = setOf("query", "displayname", "code")

private fun containsSensitiveMaterial(value: Any?, allowUserText: Boolean = false): Boolean =
    when (value) {
        is Map<*, *> ->
            value.entries.any { (key, item) ->
                val normalizedKey = key?.toString()?.lowercase().orEmpty()
                forbiddenFragments.any(normalizedKey::contains) ||
                    containsSensitiveMaterial(item, normalizedKey in userInputFields)
            }
        is Iterable<*> -> value.any { containsSensitiveMaterial(it, allowUserText) }
        is String -> !allowUserText && forbiddenFragments.any(value.lowercase()::contains)
        else -> false
    }
