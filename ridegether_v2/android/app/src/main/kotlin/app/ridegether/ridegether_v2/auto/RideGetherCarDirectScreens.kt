package app.ridegether.ridegether_v2.auto

import android.graphics.Color
import android.graphics.Bitmap
import android.text.Spannable
import android.text.SpannableString
import android.util.Log
import androidx.activity.OnBackPressedCallback
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarIcon
import androidx.car.app.model.Distance
import androidx.car.app.model.DistanceSpan
import androidx.car.app.model.DurationSpan
import androidx.car.app.model.Header
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import androidx.core.graphics.drawable.IconCompat
import androidx.car.app.navigation.model.RoutePreviewNavigationTemplate
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.google.android.gms.maps.CameraUpdateFactory
import com.google.android.gms.maps.model.LatLng
import com.google.android.gms.maps.model.LatLngBounds
import com.google.android.gms.maps.model.Marker
import com.google.android.gms.maps.model.MarkerOptions
import com.google.android.gms.maps.model.Polyline
import com.google.android.gms.maps.model.PolylineOptions
import com.google.maps.flutter.navigation.AndroidAutoBaseScreen
import java.util.Locale

internal object RideGetherCarJoinQrCode {
    fun isValidModules(modules: List<List<Boolean>>): Boolean =
        modules.size in 21..57 && modules.all { it.size == modules.size }

    fun iconFromModules(modules: List<List<Boolean>>): CarIcon? {
        val moduleCount = modules.size
        if (!isValidModules(modules)) return null
        val imageSize = 384
        val quietZone = 4
        val totalModules = moduleCount + quietZone * 2
        val modulePixels = imageSize / totalModules
        if (modulePixels < 4) return null
        val offset = (imageSize - totalModules * modulePixels) / 2
        val bitmap = Bitmap.createBitmap(imageSize, imageSize, Bitmap.Config.RGB_565)
        bitmap.eraseColor(Color.WHITE)
        for (row in 0 until moduleCount) {
            for (column in 0 until moduleCount) {
                if (!modules[row][column]) continue
                val left = offset + (column + quietZone) * modulePixels
                val top = offset + (row + quietZone) * modulePixels
                for (y in top until top + modulePixels) {
                    for (x in left until left + modulePixels) bitmap.setPixel(x, y, Color.BLACK)
                }
            }
        }
        return CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build()
    }
}

internal object RideGetherCarJoinQrTemplate {
    fun build(loading: Boolean, message: String, joinCode: String?, qrIcon: CarIcon?): PaneTemplate {
        val pane = Pane.Builder()
        if (loading) {
            pane.setLoading(true)
        } else if (joinCode != null && qrIcon != null) {
            pane.setImage(qrIcon)
            pane.addRow(Row.Builder().setTitle("Ride code: $joinCode").addText("Scan while parked").build())
        } else {
            pane.addRow(Row.Builder().setTitle(message).build())
            joinCode?.let { pane.addRow(Row.Builder().setTitle("Ride code: $it").build()) }
        }
        @Suppress("DEPRECATION")
        return PaneTemplate.Builder(pane.build()).setTitle("Join QR").setHeaderAction(Action.BACK).build()
    }
}

internal class RideGetherCarRequestRevision {
    private var revision = 0L

    fun next(): Long = ++revision

    fun isCurrent(value: Long): Boolean = value == revision
}

internal object RideGetherCarInputPolicy {
    fun canShowWaitingOptions(role: String?, status: String?): Boolean =
        role == "leader" && status == "waiting"

    fun canShareJoinQr(role: String?, rideStatus: String?, progressStatus: String?, arrived: Int, members: Int): Boolean =
        role == "leader" && (rideStatus == "waiting" ||
            (rideStatus == "active" && progressStatus == "waiting" && members > 0 && arrived >= members))

    fun dwellComplete(seconds: Int, departure: String?, nowMillis: Long = System.currentTimeMillis()): Boolean =
        seconds == 0 || departure?.let { runCatching { nowMillis >= java.time.Instant.parse(it).toEpochMilli() }.getOrDefault(false) } == true
    fun canEditWaitingStops(role: String?, status: String?, hasRoute: Boolean): Boolean =
        role == "leader" && status == "waiting" && hasRoute

    fun waitingStopIndices(count: Int, page: Int): IntRange {
        val start = (page.coerceAtLeast(0) * 4).coerceAtMost(8)
        return start until minOf(count.coerceIn(0, 8), start + 4)
    }
    fun <T> activeRouteSuggestions(values: List<T>, reservedRows: Int = 1): List<T> =
        values.take((5 - reservedRows).coerceIn(0, 5))

    fun canResumeGroupStop(status: String?, arrived: Int, members: Int): Boolean =
        status == "waiting" && members > 0 && arrived >= members

    fun groupStopAction(status: String?): String =
        if (status == "waiting") "resume" else "skip"

    fun normalizeRideCode(value: String): String? {
        val input = value.trim().uppercase(Locale.ROOT)
        if (!input.matches(Regex("^[A-Z0-9]{4}-?[A-Z0-9]{4}$"))) return null
        return input.replace("-", "")
    }

    fun displayName(value: String): String? {
        val trimmed = value.trim()
        return trimmed.takeIf {
            it.isNotEmpty() && it.length <= 32 && it.none(Char::isISOControl)
        }
    }

    fun failureMessage(code: String?): String =
        when (code) {
            "phone_setup_required" -> "Complete setup on phone"
            "operation_in_progress" -> "Finish the previous ride setup first."
            "action_not_available" -> "Finish your current ride first."
            "draft_changed" -> "Ride setup changed. Start again."
            "location_unavailable" -> "Could not get current location. Try again."
            "invalid_code", "ride_not_found", "ride_ended" ->
                "Ride code is no longer valid. Check it on your phone."
            "selection_expired" -> "Search again to refresh the results."
            "route_waypoint_limit" -> "The itinerary already has eight stops."
            "active_route_change_not_enabled" -> "The ride has already started."
            "duplicate_stop" -> "That stop is already in the itinerary."
            "proposal_expired", "proposal_not_pending" -> "This request is no longer pending. Refresh requests."
            "proposal_not_found" -> "This request is no longer available."
            "proposal_owner_only", "leader_only" -> "This action is not available for your role."
            "route_version_mismatch" -> "The group route changed. Preview routes again."
            "route_candidate_required" -> "The route changed. Preview routes again."
            "route_proof_unavailable" -> "Route changes with stops are temporarily unavailable."
            "stop_progress_changed" -> "Stop progress changed. Preview routes again."
            "stop_waiting" -> "Resume or skip the stop before changing the route."
            "group_not_ready" -> "Wait for every rider to arrive, or skip the stop."
            "stop_dwell_not_complete" -> "The planned wait is not complete yet."
            "route_unavailable", "route_invalid" ->
                "Route unavailable. Choose another destination."
            else -> "Could not complete the request. Try again."
        }
}

class RideGetherCarDestinationSearchScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
    private val isOriginSearch: Boolean = false,
    private val originName: String? = null,
) : Screen(carContext) {
    private var items: List<Map<*, *>> = emptyList()
    private var isLoading = false
    private var message: String? = null
    private val requests = RideGetherCarRequestRevision()

    init {
        if (!isOriginSearch) loadRecentDestinations()
    }

    override fun onGetTemplate(): Template {
        val builder = SearchTemplate.Builder(
            object : SearchTemplate.SearchCallback {
                override fun onSearchSubmitted(searchText: String) {
                    search(searchText)
                }
            },
        )
            .setHeaderAction(Action.BACK)
            .setSearchHint(if (isOriginSearch) "Search starting location" else "Search destination")
            .setShowKeyboardByDefault(false)
        if (isLoading) {
            builder.setLoading(true)
        } else {
            builder.setItemList(itemList(items, message))
        }
        return builder.build()
    }

    private fun loadRecentDestinations() {
        val request = requests.next()
        isLoading = true
        runtimeBridge.execute(
            CarRuntimeAction.create("recentDestinations", emptyMap()),
        ) { result ->
            if (!requests.isCurrent(request)) return@execute
            isLoading = false
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            items = result.items()
            invalidate()
        }
    }

    private fun search(value: String) {
        val request = requests.next()
        val query = value.trim()
        if (query.isEmpty() || query.length > 100) {
            isLoading = false
            message = "Enter a shorter destination search."
            items = emptyList()
            invalidate()
            return
        }
        isLoading = true
        message = null
        items = emptyList()
        invalidate()
        runtimeBridge.execute(
            CarRuntimeAction.create("searchPlaces", mapOf("query" to query)),
        ) { result ->
            if (!requests.isCurrent(request)) return@execute
            isLoading = false
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            items = result.items()
            invalidate()
        }
    }

    private fun selectPlace(selectionId: String) {
        val request = requests.next()
        isLoading = true
        message = null
        items = emptyList()
        invalidate()
        runtimeBridge.execute(
            CarRuntimeAction.create(
                if (isOriginSearch) "selectOrigin" else "selectDestination",
                mapOf("selectionId" to selectionId),
            ),
        ) { result ->
            if (!requests.isCurrent(request)) return@execute
            isLoading = false
            if (isOriginSearch && result.errorCode == null) {
                val data = result.value?.get("data") as? Map<*, *>
                val selectedOriginName = data?.get("originName") as? String
                    ?: "Selected location"
                screenManager.push(
                    RideGetherCarDestinationSearchScreen(
                        carContext,
                        runtimeBridge,
                        originName = selectedOriginName,
                    ),
                )
                return@execute
            }
            val routeItems = result.items()
            if (result.errorCode != null) {
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                items = emptyList()
                invalidate()
            } else if (routeItems.isEmpty()) {
                message = "No routes found. Search for another destination."
                items = emptyList()
                invalidate()
            } else {
                screenManager.push(
                    RideGetherCarRouteChoiceScreen(carContext, runtimeBridge, routeItems),
                )
            }
        }
    }

    private fun itemList(values: List<Map<*, *>>, emptyMessage: String?): ItemList {
        val builder = ItemList.Builder()
        if (isOriginSearch) {
            builder.addItem(
                Row.Builder()
                    .setTitle("Use current location")
                    .setOnClickListener { selectPlace("current-location") }
                    .build(),
            )
        }
        emptyMessage?.let { errorMessage ->
            builder.addItem(Row.Builder().setTitle(errorMessage).build())
        }
        originName?.let { name ->
            builder.addItem(Row.Builder().setTitle("From: $name").build())
        }
        if (values.isEmpty() && !isOriginSearch) {
            builder.addItem(Row.Builder().setTitle(emptyMessage ?: "No recent destinations").build())
        } else {
            values.take(if (isOriginSearch || originName != null) 4 else 5).forEach { value ->
                val selectionId = value["id"] as? String ?: return@forEach
                val title = value["title"] as? String ?: return@forEach
                builder.addItem(
                    Row.Builder()
                        .setTitle(title)
                        .setOnClickListener { selectPlace(selectionId) }
                        .build(),
                )
            }
        }
        return builder.build()
    }
}

class RideGetherCarRouteChoiceScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
    private val routes: List<Map<*, *>>,
    private val onRouteSelected: ((String) -> Unit)? = null,
) : AndroidAutoBaseScreen(carContext) {
    private var message: String? = null
    private var selectedRouteIndex = 0
    private var drawnRouteId: String? = null
    private var routePolyline: Polyline? = null
    private var originMarker: Marker? = null
    private var destinationMarker: Marker? = null

    @Suppress("DEPRECATION")
    override fun onGetTemplate(): Template {
        drawSelectedRoute()
        message?.let {
            return MessageTemplate.Builder(it).setHeaderAction(Action.BACK).build()
        }
        val list = ItemList.Builder()
            .setSelectedIndex(selectedRouteIndex.coerceIn(0, (routes.size - 1).coerceAtLeast(0)))
            .setOnSelectedListener { index ->
                if (index in routes.indices) {
                    selectedRouteIndex = index
                    drawnRouteId = null
                    invalidate()
                }
            }
        routes.take(5).forEachIndexed { index, route ->
            val seconds = (route["durationS"] as? Number)?.toLong() ?: return@forEachIndexed
            val meters = (route["distanceM"] as? Number)?.toInt() ?: return@forEachIndexed
            list.addItem(previewRow(seconds, meters, index == selectedRouteIndex))
        }
        return RoutePreviewNavigationTemplate.Builder()
            .setHeader(Header.Builder().setStartHeaderAction(Action.BACK).setTitle("Choose a route").build())
            .setItemList(list.build())
            .setMapActionStrip(ActionStrip.Builder().addAction(Action.PAN).build())
            .setNavigateAction(
                Action.Builder()
                    .setTitle("Use route")
                    .setOnClickListener {
                        val selectionId = routes.getOrNull(selectedRouteIndex)?.get("id") as? String
                        if (selectionId != null) {
                            if (onRouteSelected != null) onRouteSelected.invoke(selectionId)
                            else requestDisplayName(selectionId)
                        }
                    }
                    .build(),
            )
            .build()
    }

    private fun previewRow(durationSeconds: Long, distanceMeters: Int, selected: Boolean): Row {
        val durationMinutes = ((durationSeconds + 30) / 60).coerceAtLeast(1)
        val durationText = "$durationMinutes min"
        val distanceText = if (distanceMeters >= 1000) {
            String.format(Locale.US, "%.1f km", distanceMeters / 1000.0)
        } else {
            "$distanceMeters m"
        }
        val title = "$durationText - $distanceText"
        val durationEnd = durationText.length
        val distanceStart = durationEnd + 3
        val distance = if (distanceMeters >= 1000) {
            Distance.create(distanceMeters / 1000.0, Distance.UNIT_KILOMETERS)
        } else {
            Distance.create(distanceMeters.toDouble(), Distance.UNIT_METERS)
        }
        val styledTitle = SpannableString(title).apply {
            setSpan(DurationSpan.create(durationSeconds), 0, durationEnd, Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
            setSpan(DistanceSpan.create(distance), distanceStart, title.length, Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        return Row.Builder()
            .setTitle(styledTitle)
            .addText(if (selected) "Route shown on map" else "Select to preview")
            .build()
    }

    private fun drawSelectedRoute() {
        val route = routes.getOrNull(selectedRouteIndex) ?: return
        val selectionId = route["id"] as? String ?: return
        val map = mGoogleMap ?: return
        if (drawnRouteId == selectionId) return
        val points = runCatching {
            CarRoutePolyline.decode(route["encodedPolyline"] as? String ?: "")
        }.getOrNull()?.takeIf { it.size >= 2 } ?: return

        routePolyline?.remove()
        originMarker?.remove()
        destinationMarker?.remove()
        routePolyline = map.addPolyline(
            PolylineOptions().addAll(points).color(Color.rgb(25, 115, 232)).width(12f),
        )
        originMarker = map.addMarker(MarkerOptions().position(points.first()).title("Start"))
        destinationMarker = map.addMarker(MarkerOptions().position(points.last()).title("Destination"))
        val bounds = LatLngBounds.builder().apply { points.forEach(::include) }.build()
        runCatching { map.animateCamera(CameraUpdateFactory.newLatLngBounds(bounds, 64)) }
        drawnRouteId = selectionId
    }

    private fun requestDisplayName(selectionId: String) {
        if (runtimeBridge.latestSnapshot().hasProfileDisplayName) {
            prepareRoute(selectionId, null)
            return
        }
        screenManager.push(
            RideGetherCarDisplayNameScreen(carContext) { displayName ->
                prepareRoute(selectionId, displayName)
            },
        )
    }

    private fun prepareRoute(selectionId: String, displayName: String?) {
        runtimeBridge.execute(
            CarRuntimeAction.create(
                "selectRoute",
                mapOf("selectionId" to selectionId, "displayName" to displayName),
            ),
        ) { result ->
            if (result.errorCode == null) {
                screenManager.popToRoot()
            } else {
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                invalidate()
            }
        }
    }
}

internal object CarRoutePolyline {
    fun decode(encoded: String): List<LatLng> {
        val points = mutableListOf<LatLng>()
        var index = 0
        var latitude = 0
        var longitude = 0

        fun component(): Int {
            var result = 0
            var shift = 0
            while (true) {
                require(index < encoded.length) { "Malformed encoded polyline" }
                val value = encoded[index++].code - 63
                require(value in 0..63) { "Malformed encoded polyline" }
                result = result or ((value and 0x1f) shl shift)
                if (value < 0x20) break
                shift += 5
                require(shift <= 30) { "Malformed encoded polyline" }
            }
            return if ((result and 1) != 0) (result shr 1).inv() else result shr 1
        }

        while (index < encoded.length) {
            latitude += component()
            longitude += component()
            points += LatLng(latitude / 1e5, longitude / 1e5)
        }
        return points
    }
}

class RideGetherCarDisplayNameScreen(
    carContext: CarContext,
    private val onNameEntered: (String) -> Unit,
) : Screen(carContext) {
    private var message: String? = null
    private var enteredName: String? = null

    override fun onGetTemplate(): Template {
        enteredName?.let { name ->
            return ListTemplate.Builder()
                .setHeader(
                    Header.Builder()
                        .setStartHeaderAction(Action.BACK)
                        .setTitle("Rider name")
                        .build(),
                )
                .setSingleList(
                    ItemList.Builder()
                        .addItem(
                            Row.Builder()
                                .setTitle("Continue")
                                .addText("Rider: $name")
                                .setOnClickListener {
                                    screenManager.pop()
                                    onNameEntered(name)
                                }
                                .build(),
                        )
                        .build(),
                )
                .build()
        }
        val builder = SearchTemplate.Builder(
            object : SearchTemplate.SearchCallback {
                override fun onSearchSubmitted(searchText: String) {
                    val name = RideGetherCarInputPolicy.displayName(searchText)
                    if (name == null) {
                        message = "Enter a name up to 32 characters."
                        invalidate()
                    } else {
                        enteredName = name
                        invalidate()
                    }
                }
            },
        )
            .setHeaderAction(Action.BACK)
            .setSearchHint("Your rider name")
            .setShowKeyboardByDefault(false)
        message?.let {
            builder.setItemList(
                ItemList.Builder()
                    .addItem(Row.Builder().setTitle(it).build())
                    .build(),
            )
        }
        return builder.build()
    }
}

class RideGetherCarJoinCodeScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
    private val displayName: String?,
) : Screen(carContext) {
    private var isLoading = false
    private var message: String? = null

    override fun onGetTemplate(): Template {
        val builder = SearchTemplate.Builder(
            object : SearchTemplate.SearchCallback {
                override fun onSearchSubmitted(searchText: String) {
                    submitCode(searchText)
                }
            },
        )
            .setHeaderAction(Action.BACK)
            .setSearchHint("Enter 8-character ride code")
            .setShowKeyboardByDefault(false)
        if (isLoading) {
            builder.setLoading(true)
        } else if (message != null) {
            val list = ItemList.Builder()
            list.addItem(Row.Builder().setTitle(message!!).build())
            builder.setItemList(list.build())
        }
        return builder.build()
    }

    private fun submitCode(value: String) {
        val code = RideGetherCarInputPolicy.normalizeRideCode(value)
        if (code == null) {
            message = "Enter a valid 8-character ride code."
            invalidate()
            return
        }
        isLoading = true
        message = null
        invalidate()
        runtimeBridge.execute(
            CarRuntimeAction.create(
                "previewJoin",
                mapOf("code" to code, "displayName" to displayName),
            ),
        ) { result ->
            isLoading = false
            if (result.errorCode == null) {
                screenManager.popToRoot()
            } else {
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                invalidate()
            }
        }
    }
}

class RideGetherCarJoinQrScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
) : Screen(carContext) {
    private var loading = true
    private var message = "Preparing Join QR"
    private var qrIcon: CarIcon? = null
    private var joinCode: String? = null

    init {
        runtimeBridge.execute(CarRuntimeAction.create("getJoinQr", emptyMap())) { result ->
            loading = false
            val data = result.value?.get("data") as? Map<*, *>
            if (result.errorCode != null || data == null) {
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
            } else {
                joinCode = data["joinCode"] as? String
                qrIcon = parseModules(data["qrModules"])?.let(RideGetherCarJoinQrCode::iconFromModules)
                message = if (qrIcon == null || joinCode == null) {
                    "Join QR unavailable. Use the ride code on your phone."
                } else {
                    "Scan with another phone while stopped. Ride code: $joinCode"
                }
            }
            invalidate()
        }
    }

    override fun onGetTemplate(): Template =
        RideGetherCarJoinQrTemplate.build(loading, message, joinCode, qrIcon)

    private fun parseModules(value: Any?): List<List<Boolean>>? {
        val rows = value as? List<*> ?: return null
        if (rows.size !in 21..57) return null
        val result = mutableListOf<List<Boolean>>()
        for (row in rows) {
            val cells = row as? List<*> ?: return null
            if (cells.size != rows.size) return null
            val decoded = cells.map { it as? Boolean ?: return null }
            result += decoded
        }
        return result
    }
}

class RideGetherCarWaitingOptionsScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val snapshot = runtimeBridge.latestSnapshot()
        val ride = snapshot.ride
        if (ride == null || !RideGetherCarInputPolicy.canShowWaitingOptions(ride.role, snapshot.rideStatus)) {
            return MessageTemplate.Builder("Ride options are no longer available.")
                .setHeaderAction(Action.BACK)
                .build()
        }
        val list = ItemList.Builder()
            .addItem(Row.Builder().setTitle("Show Join QR while parked").setOnClickListener {
                screenManager.push(RideGetherCarJoinQrScreen(carContext, runtimeBridge))
            }.build())
        if (ride.activeRouteAvailable) {
            list.addItem(Row.Builder().setTitle("Edit stops").setOnClickListener {
                screenManager.push(RideGetherCarWaitingStopsScreen(carContext, runtimeBridge))
            }.build())
        }
        return ListTemplate.Builder()
            .setHeader(Header.Builder().setTitle("Ride options").setStartHeaderAction(Action.BACK).build())
            .setSingleList(list.build())
            .build()
    }
}

class RideGetherCarStopManagementScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
) : Screen(carContext) {
    private val markerName = "active-stop-${java.util.UUID.randomUUID()}"
    private var isLoading = false
    private var message: String? = null
    private var active = false
    private val timer = android.os.Handler(android.os.Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            if (!active) return
            invalidate()
            val ride = runtimeBridge.latestSnapshot().ride ?: return
            if (ride.routeProgressStatus == "waiting" && ride.minimumDepartureAt != null && !RideGetherCarInputPolicy.dwellComplete(ride.currentDwellS, ride.minimumDepartureAt)) timer.postDelayed(this, 1000)
        }
    }
    private val observer: (NativeCarRuntimeSnapshot) -> Unit = { invalidate(); timer.removeCallbacks(tick); if (active) timer.post(tick) }
    init {
        setMarker(markerName)
        runtimeBridge.addObserver(observer)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) { active = true; timer.post(tick) }
            override fun onStop(owner: LifecycleOwner) { active = false; timer.removeCallbacks(tick) }
            override fun onDestroy(owner: LifecycleOwner) { runtimeBridge.removeObserver(observer); timer.removeCallbacks(tick) }
        })
    }

    override fun onGetTemplate(): Template {
        val ride = runtimeBridge.latestSnapshot().ride
            ?: return MessageTemplate.Builder("Ride state is unavailable.")
                .setHeader(
                    Header.Builder()
                        .setStartHeaderAction(Action.BACK)
                        .setTitle("Group stop")
                        .build(),
                )
                .build()
        val stopIndex = ride.nextStopIndex
        val stopName = stopIndex?.let(ride.waypointNames::getOrNull)
        val routeVersion = ride.routeVersion
        val waiting = ride.routeProgressStatus == "waiting"
        val dwellComplete = RideGetherCarInputPolicy.dwellComplete(ride.currentDwellS, ride.minimumDepartureAt)
        val everyoneArrived = RideGetherCarInputPolicy.canResumeGroupStop(
            ride.routeProgressStatus,
            ride.arrivedMemberCount,
            ride.memberCount,
        )
        val list = ItemList.Builder()
        if (ride.role == "leader" && ride.rideStatus == "active") {
            list.addItem(Row.Builder().setTitle("Route requests").setOnClickListener {
                screenManager.push(RideGetherCarProposalScreen(carContext, runtimeBridge))
            }.build())
        }
        list.addItem(
            Row.Builder()
                .setTitle(stopName?.let { "Stop: $it" } ?: "No remaining group stop")
                .addText(
                    if (waiting) {
                        "${ride.arrivedMemberCount}/${ride.memberCount} riders arrived"
                    } else {
                        "The group is travelling to this stop"
                    },
                )
                .apply { stopIndex?.let { ride.waypointPlans.getOrNull(it) }?.takeIf { it.isNotEmpty() }?.let { addText(it) } }
                .build(),
        )
        if (waiting && !everyoneArrived) {
            list.addItem(
                Row.Builder()
                    .setTitle("Continue when everyone arrives")
                    .addText("${ride.memberCount - ride.arrivedMemberCount} riders still travelling")
                    .build(),
            )
        } else if (waiting && !dwellComplete) {
            val seconds = ride.minimumDepartureAt?.let { runCatching { ((java.time.Instant.parse(it).toEpochMilli() - System.currentTimeMillis()) / 1000).coerceAtLeast(0) }.getOrNull() }
            list.addItem(Row.Builder().setTitle("Planned wait in progress").addText(seconds?.let { "${(it + 59) / 60} min remaining" } ?: "Waiting for group departure time").build())
        } else if (ride.role == "leader" && waiting && stopIndex != null && routeVersion != null && stopName != null) {
            list.addItem(
                Row.Builder()
                    .setTitle("Continue to next stop")
                    .setOnClickListener { update(RideGetherCarInputPolicy.groupStopAction("waiting"), routeVersion, stopIndex) }
                    .build(),
            )
        }
        if (RideGetherCarInputPolicy.canShareJoinQr(ride.role, ride.rideStatus, ride.routeProgressStatus, ride.arrivedMemberCount, ride.memberCount)) {
            list.addItem(Row.Builder().setTitle("Show Join QR while parked").setOnClickListener {
                screenManager.push(RideGetherCarJoinQrScreen(carContext, runtimeBridge))
            }.build())
        }
        if (ride.role == "leader" && stopIndex != null && routeVersion != null && stopName != null) {
            list.addItem(
                Row.Builder()
                    .setTitle("Skip this stop")
                    .setOnClickListener { update("skip", routeVersion, stopIndex) }
                    .build(),
            )
        }
        if (ride.role == "leader" && ride.rideStatus == "active" &&
            ride.routeProgressStatus != "waiting" && stopIndex != null &&
            routeVersion != null && stopName != null
        ) {
            list.addItem(Row.Builder().setTitle("Edit stop plan").setOnClickListener {
                screenManager.push(
                    RideGetherCarStopPlanScreen(
                        carContext,
                        stopName,
                        ride.waypointMetadata.getOrNull(stopIndex) ?: NativeStopPlan(),
                        preview = { plan -> previewActiveStopChange("plan", stopIndex, routeVersion, plan) },
                        onRemove = { previewActiveStopChange("remove", stopIndex, routeVersion) },
                    ),
                )
            }.build())
        }
        message?.let { list.addItem(Row.Builder().setTitle(it).build()) }
        if (isLoading) list.addItem(Row.Builder().setTitle("Updating group route…").build())
        return ListTemplate.Builder()
            .setHeader(
                Header.Builder()
                    .setStartHeaderAction(Action.BACK)
                    .setTitle("Group stop")
                    .build(),
            )
            .setSingleList(list.build())
            .build()
    }

    private fun update(action: String, routeVersion: Int, stopIndex: Int) {
        if (isLoading) return
        isLoading = true
        message = null
        invalidate()
        runtimeBridge.execute(
            CarRuntimeAction.create(
                "updateRouteProgress",
                mapOf("action" to action, "routeVersion" to routeVersion, "stopIndex" to stopIndex),
            ),
        ) { result ->
            isLoading = false
            if (result.errorCode == null) {
                screenManager.pop()
            } else {
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                invalidate()
            }
        }
    }

    private fun previewActiveStopChange(action: String, stopIndex: Int, routeVersion: Int, plan: NativeStopPlan? = null) {
        if (isLoading) return
        isLoading = true
        message = null
        invalidate()
        val payload = mutableMapOf<String, Any?>(
            "action" to action,
            "stopIndex" to stopIndex,
            "routeVersion" to routeVersion,
        )
        if (plan != null) {
            payload["category"] = plan.category
            payload["dwellS"] = plan.dwellS
            payload["notes"] = plan.notes
        }
        runtimeBridge.execute(CarRuntimeAction.create("previewActiveStopPlanEdit", payload)) { result ->
            isLoading = false
            val routes = (result.value?.get("data") as? Map<*, *>)?.get("items") as? List<*>
            val data = result.value?.get("data") as? Map<*, *>
            if (result.errorCode != null || routes.isNullOrEmpty() || data == null) {
                message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage) ?: "No routes found."
                invalidate()
                return@execute
            }
            val stopNames = (data["waypointNames"] as? List<*>)?.filterIsInstance<String>().orEmpty()
            val destination = data["destinationName"] as? String ?: "Destination"
            @Suppress("UNCHECKED_CAST")
            screenManager.push(RideGetherCarRouteChoiceScreen(carContext, runtimeBridge, routes.filterIsInstance<Map<*, *>>() as List<Map<*, *>>) { selectionId ->
                screenManager.push(RideGetherCarWaitingRouteConfirmScreen(
                    carContext, runtimeBridge, selectionId, stopNames, destination, "replaceActiveRoute",
                ) {
                    screenManager.popTo(markerName)
                    invalidate()
                })
            })
            invalidate()
        }
    }
}

class RideGetherCarWaitingStopsScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
) : Screen(carContext) {
    private var page = 0
    private var selectedIndex: Int? = null
    private var searching = false
    private var loading = false
    private var message: String? = null
    private var items: List<Map<*, *>> = emptyList()
    private var destroyed = false
    private val requests = RideGetherCarRequestRevision()
    private val markerName = "waiting-stops-${java.util.UUID.randomUUID()}"
    private val observer: (NativeCarRuntimeSnapshot) -> Unit = { if (!destroyed) invalidate() }

    init {
        setMarker(markerName)
        runtimeBridge.addObserver(observer)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                destroyed = true
                requests.next()
                runtimeBridge.removeObserver(observer)
            }
        })
    }

    override fun onGetTemplate(): Template {
        val snapshot = runtimeBridge.latestSnapshot()
        val ride = snapshot.ride
        if (ride == null || !RideGetherCarInputPolicy.canEditWaitingStops(ride.role, snapshot.rideStatus, ride.activeRouteAvailable)) {
            return MessageTemplate.Builder("Stop editing is no longer available.").setHeaderAction(Action.BACK).build()
        }
        if (searching) return searchTemplate()
        val names = ride.waypointNames
        val header = Header.Builder().setStartHeaderAction(Action.BACK).setTitle("Edit stops")
        val list = ItemList.Builder()
        val index = selectedIndex
        if (index != null && index in names.indices) {
            header.setTitle(names[index])
            list.addItem(Row.Builder().setTitle("Back to stops").setOnClickListener { showStops() }.build())
            val version = ride.routeVersion ?: 0
            list.addItem(Row.Builder().setTitle("Edit stop plan").setOnClickListener {
                screenManager.push(RideGetherCarStopPlanScreen(carContext, names[index], ride.waypointMetadata.getOrNull(index) ?: NativeStopPlan()) { plan ->
                    screenManager.pop()
                    preview(CarRuntimeAction.create("previewWaitingRouteEdit", mapOf("action" to "plan", "stopIndex" to index, "routeVersion" to version, "category" to plan.category, "dwellS" to plan.dwellS, "notes" to plan.notes)))
                })
            }.build())
            if (index > 0) list.addItem(editRow("Move earlier", "moveUp", index, version))
            if (index < names.size - 1) list.addItem(editRow("Move later", "moveDown", index, version))
            list.addItem(editRow("Remove stop", "remove", index, version))
        } else {
            selectedIndex = null
            page = minOf(page, ((names.size - 1).coerceAtLeast(0) / 4))
            if (!loading && names.size < 8) {
                header.addEndHeaderAction(Action.Builder().setTitle("Add stop").setOnClickListener {
                    searching = true
                    message = null
                    items = emptyList()
                    invalidate()
                }.build())
            }
            if (!loading && page > 0) header.addEndHeaderAction(Action.Builder().setTitle("Previous").setOnClickListener { page--; invalidate() }.build())
            RideGetherCarInputPolicy.waitingStopIndices(names.size, page).forEach { stopIndex ->
                list.addItem(Row.Builder().setTitle("${stopIndex + 1}. ${names[stopIndex]}").apply { ride.waypointPlans.getOrNull(stopIndex)?.takeIf { it.isNotEmpty() }?.let { addText(it) } }.setOnClickListener { selectedIndex = stopIndex; invalidate() }.build())
            }
            if ((page + 1) * 4 < names.size) {
                list.addItem(Row.Builder().setTitle("More stops").setOnClickListener { page++; invalidate() }.build())
            } else {
                list.addItem(Row.Builder().setTitle(message ?: "Final: ${ride.destinationName}").build())
            }
        }
        val builder = ListTemplate.Builder().setHeader(header.build())
        if (loading) builder.setLoading(true) else builder.setSingleList(list.build())
        return builder.build()
    }

    private fun editRow(title: String, action: String, index: Int, version: Int): Row = Row.Builder()
        .setTitle(title).setOnClickListener { preview(CarRuntimeAction.create("previewWaitingRouteEdit", mapOf("action" to action, "stopIndex" to index, "routeVersion" to version))) }.build()

    private fun searchTemplate(): Template {
        val builder = SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchSubmitted(searchText: String) {
                val query = searchText.trim()
                if (query.isEmpty() || query.length > 100) {
                    message = "Enter a shorter stop search."
                    invalidate()
                    return
                }
                val request = requests.next()
                loading = true
                invalidate()
                runtimeBridge.execute(CarRuntimeAction.create("searchWaitingStopPlaces", mapOf("query" to query))) { result ->
                    if (!requests.isCurrent(request)) return@execute
                    loading = false
                    items = result.items()
                    message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
                        ?: if (items.isEmpty()) "No stops found." else null
                    invalidate()
                }
            }
        }).setHeaderAction(Action.BACK).setSearchHint("Search for a stop").setShowKeyboardByDefault(false)
        if (loading) builder.setLoading(true) else {
            val list = ItemList.Builder().addItem(Row.Builder().setTitle("Back to stops").setOnClickListener { showStops() }.build())
            if (message != null) list.addItem(Row.Builder().setTitle(message!!).build())
            else items.take(4).forEach { item ->
                val id = item["id"] as? String ?: return@forEach
                val title = item["title"] as? String ?: return@forEach
                list.addItem(Row.Builder().setTitle(title).setOnClickListener {
                    preview(CarRuntimeAction.create("previewWaitingStop", mapOf("selectionId" to id)))
                }.build())
            }
            builder.setItemList(list.build())
        }
        return builder.build()
    }

    private fun showStops() {
        requests.next()
        selectedIndex = null
        searching = false
        loading = false
        message = null
        invalidate()
    }

    private fun preview(action: CarRuntimeAction) {
        val request = requests.next()
        loading = true
        message = null
        invalidate()
        runtimeBridge.execute(action) { result ->
            if (!requests.isCurrent(request)) return@execute
            loading = false
            val routes = result.items()
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            if (message != null || routes.isEmpty()) {
                message = message ?: "No routes found."
                invalidate()
                return@execute
            }
            val data = result.value?.get("data") as? Map<*, *> ?: return@execute
            val stops = (data["waypointNames"] as? List<*>)?.filterIsInstance<String>().orEmpty()
            val destination = data["destinationName"] as? String ?: "Destination"
            screenManager.push(RideGetherCarRouteChoiceScreen(carContext, runtimeBridge, routes) { selectionId ->
                screenManager.push(RideGetherCarWaitingRouteConfirmScreen(carContext, runtimeBridge, selectionId, stops, destination) {
                    screenManager.popTo(markerName)
                    if (!destroyed) showStops()
                })
            })
            invalidate()
        }
    }
}

class RideGetherCarStopPlanScreen(
    carContext: CarContext,
    private val stopName: String,
    initial: NativeStopPlan,
    private val onRemove: (() -> Unit)? = null,
    private val preview: (NativeStopPlan) -> Unit,
) : Screen(carContext) {
    private var plan = initial
    private var editingNotes = false

    override fun onGetTemplate(): Template {
        if (editingNotes) return SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchSubmitted(searchText: String) {
                if (searchText.length > 160) return
                plan = plan.copy(notes = searchText.trim())
                editingNotes = false
                invalidate()
            }
        }).setHeaderAction(Action.BACK).setSearchHint("Stop notes").setInitialSearchText(plan.notes)
            .setItemList(ItemList.Builder()
                .addItem(Row.Builder().setTitle("Clear notes").setOnClickListener { plan = plan.copy(notes = ""); editingNotes = false; invalidate() }.build())
                .addItem(Row.Builder().setTitle("Back to plan").setOnClickListener { editingNotes = false; invalidate() }.build()).build()).build()
        val list = ItemList.Builder()
            .addItem(Row.Builder().setTitle("Category: ${plan.category}").setOnClickListener {
                choose("Category", listOf("fuel", "food", "rest", "meetup", "sightseeing", "other")) { plan = plan.copy(category = it) }
            }.build())
            .addItem(Row.Builder().setTitle("Planned wait: ${(plan.dwellS + 59) / 60} min").setOnClickListener {
                choose("Planned wait (min)", listOf("0", "5", "10", "15", "30", "60", "120")) { plan = plan.copy(dwellS = it.toInt() * 60) }
            }.build())
            .addItem(Row.Builder().setTitle("Notes").addText(plan.notes.ifEmpty { "None" }).setOnClickListener { editingNotes = true; invalidate() }.build())
        onRemove?.let { remove -> list.addItem(Row.Builder().setTitle("Remove stop").setOnClickListener(remove).build()) }
        return ListTemplate.Builder().setHeader(Header.Builder().setTitle(stopName).setStartHeaderAction(Action.BACK)
            .addEndHeaderAction(Action.Builder().setTitle("Preview").setOnClickListener { preview(plan) }.build()).build())
            .setSingleList(list.build()).build()
    }

    private fun choose(title: String, options: List<String>, selected: (String) -> Unit) {
        screenManager.push(object : Screen(carContext) {
            private var page = 0
            override fun onGetTemplate(): Template {
                val header = Header.Builder().setTitle(title).setStartHeaderAction(Action.BACK)
                if (page > 0) header.addEndHeaderAction(Action.Builder().setTitle("Previous").setOnClickListener { page--; invalidate() }.build())
                val list = ItemList.Builder()
                options.drop(page * 4).take(4).forEach { option ->
                    list.addItem(Row.Builder().setTitle(option.replaceFirstChar { it.uppercase() }).setOnClickListener {
                        selected(option); screenManager.pop(); this@RideGetherCarStopPlanScreen.invalidate()
                    }.build())
                }
                if ((page + 1) * 4 < options.size) list.addItem(Row.Builder().setTitle("More").setOnClickListener { page++; invalidate() }.build())
                return ListTemplate.Builder().setHeader(header.build()).setSingleList(list.build()).build()
            }
        })
    }
}

class RideGetherCarWaitingRouteConfirmScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
    selectionId: String,
    private val stops: List<String>,
    private val destination: String,
    private val commandType: String = "selectWaitingRoute",
    private val onFinished: () -> Unit,
) : Screen(carContext) {
    private val action = CarRuntimeAction.create(commandType, mapOf("selectionId" to selectionId))
    private var loading = false
    private var message: String? = null
    private var retryable = true

    override fun onGetTemplate(): Template {
        val summary = stops.take(3).joinToString(" -> ").ifEmpty { "None" } +
            if (stops.size > 3) " +${stops.size - 3} more" else ""
        val isActiveReplacement = commandType == "replaceActiveRoute"
        return MessageTemplate.Builder(message ?: if (isActiveReplacement) "Use this updated route for everyone?\nStops: $summary\nFinal: $destination" else "Stops: $summary\nFinal: $destination")
            .setHeaderAction(Action.BACK)
            .addAction(Action.Builder().setTitle(if (loading) "Updating" else if (!retryable) "Back" else if (commandType == "approveRouteProposal") "Approve request" else if (isActiveReplacement) "Use this route" else "Confirm stops")
                .setOnClickListener {
                    if (!loading) {
                        if (!retryable) onFinished() else {
                            loading = true
                            invalidate()
                            runtimeBridge.execute(action) { result ->
                                loading = false
                                if (result.errorCode == null) onFinished() else {
                                    message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                                    retryable = result.value?.get("retryable") as? Boolean ?: false
                                    invalidate()
                                }
                            }
                        }
                    }
                }.build())
            .addAction(Action.Builder().setTitle("Cancel").setOnClickListener { screenManager.pop() }.build())
            .build()
    }
}

class RideGetherCarProposalScreen(carContext: CarContext, private val bridge: CarRuntimeBridge) : Screen(carContext) {
    private var page = 0
    private var stage = "list"
    private var kind = "destination"
    private var items: List<Map<*, *>> = emptyList()
    private var selected: Map<*, *>? = null
    private var hasNext = false
    private var busy = false
    private var message: String? = null
    private var destroyed = false
    private val requests = RideGetherCarRequestRevision()
    private val markerName = "requests-${java.util.UUID.randomUUID()}"
    private val observer: (NativeCarRuntimeSnapshot) -> Unit = { if (!destroyed && stage == "list") load() }
    init {
        setMarker(markerName)
        bridge.addObserver(observer)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) { destroyed = true; requests.next(); bridge.removeObserver(observer) }
        })
        load()
    }
    private fun load() {
        stage = "list"
        call(CarRuntimeAction.create("listRouteProposals", mapOf("page" to page))) { result ->
            items = result.items()
            hasNext = (result.value?.get("data") as? Map<*, *>)?.get("hasNext") as? Boolean ?: false
        }
    }
    private fun call(action: CarRuntimeAction, completed: (CarRuntimeCallResult) -> Unit) {
        val request = requests.next()
        busy = true; message = null; invalidate()
        bridge.execute(action) { result ->
            if (!requests.isCurrent(request) || destroyed) return@execute
            busy = false
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            completed(result)
            invalidate()
        }
    }
    override fun onGetTemplate(): Template {
        val ride = bridge.latestSnapshot().ride
        if (ride == null || ride.rideStatus != "active") return MessageTemplate.Builder("Active ride required.").setHeaderAction(Action.BACK).build()
        if (stage == "search") return searchTemplate()
        val header = Header.Builder().setStartHeaderAction(Action.BACK).setTitle("Route requests")
        val list = ItemList.Builder()
        if (stage == "modes") {
            list.addItem(Row.Builder().setTitle("Request destination").setOnClickListener { kind = "destination"; stage = "search"; items = emptyList(); invalidate() }.build())
            list.addItem(Row.Builder().setTitle("Search along route").setOnClickListener { kind = "along_route_stop"; stage = "search"; items = emptyList(); invalidate() }.build())
        } else if (stage == "item") {
            val item = selected ?: return MessageTemplate.Builder("Refresh requests.").setHeaderAction(Action.BACK).build()
            val id = item["id"] as? String ?: ""
            header.setTitle(item["title"] as? String ?: "Request")
            list.addItem(Row.Builder().setTitle("Back to requests").setOnClickListener { load() }.build())
            if (item["pending"] == true) {
                if (ride.role == "leader") {
                    list.addItem(Row.Builder().setTitle("Review route").setOnClickListener { preview(id) }.build())
                    list.addItem(Row.Builder().setTitle("Reject request").setOnClickListener { resolve(id, "reject") }.build())
                } else if (item["own"] == true) list.addItem(Row.Builder().setTitle("Cancel request").setOnClickListener { resolve(id, "cancel") }.build())
            }
            list.addItem(Row.Builder().setTitle(message ?: item["subtitle"] as? String ?: "Request").build())
        } else {
            if (ride.role != "leader") header.addEndHeaderAction(Action.Builder().setTitle("New request").setOnClickListener { stage = "modes"; invalidate() }.build())
            if (page > 0) header.addEndHeaderAction(Action.Builder().setTitle("Previous").setOnClickListener { page--; load() }.build())
            items.take(4).forEach { item -> list.addItem(Row.Builder().setTitle(item["title"] as? String ?: "Request").addText(item["subtitle"] as? String ?: "")
                .setOnClickListener { selected = item; stage = "item"; invalidate() }.build()) }
            if (hasNext) list.addItem(Row.Builder().setTitle("More requests").setOnClickListener { page++; load() }.build())
            else if (items.isEmpty()) list.addItem(Row.Builder().setTitle(message ?: "No route requests").build())
        }
        val builder = ListTemplate.Builder().setHeader(header.build())
        if (busy) builder.setLoading(true) else builder.setSingleList(list.build())
        return builder.build()
    }
    private fun searchTemplate(): Template {
        val builder = SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchSubmitted(searchText: String) {
                call(CarRuntimeAction.create("searchProposalPlaces", mapOf("query" to searchText.trim(), "kind" to kind))) { result -> items = result.items() }
            }
        }).setHeaderAction(Action.BACK).setSearchHint(if (kind == "destination") "Request destination" else "Search along route").setShowKeyboardByDefault(false)
        if (busy) builder.setLoading(true) else {
            val list = ItemList.Builder().addItem(Row.Builder().setTitle("Back to requests").setOnClickListener { load() }.build())
            if (message != null) list.addItem(Row.Builder().setTitle(message!!).build()) else items.take(4).forEach { item ->
                val id = item["id"] as? String ?: return@forEach
                list.addItem(Row.Builder().setTitle(item["title"] as? String ?: "Place").setOnClickListener {
                    screenManager.push(RideGetherCarProposalSubmitScreen(carContext, bridge, id, item["title"] as? String ?: "Place") {
                        screenManager.popTo(markerName); if (!destroyed) load()
                    })
                }.build())
            }
            builder.setItemList(list.build())
        }
        return builder.build()
    }
    private fun resolve(id: String, action: String) = call(CarRuntimeAction.create("resolveRouteProposal", mapOf("proposalId" to id, "resolution" to action))) { if (it.errorCode == null) load() }
    private fun preview(id: String) = call(CarRuntimeAction.create("previewRouteProposal", mapOf("proposalId" to id))) { result ->
        if (result.errorCode == null && result.items().isNotEmpty()) {
            val data = result.value?.get("data") as? Map<*, *>
            val stops = (data?.get("waypointNames") as? List<*>)?.filterIsInstance<String>().orEmpty()
            val destination = data?.get("destinationName") as? String ?: "Destination"
            screenManager.push(RideGetherCarRouteChoiceScreen(carContext, bridge, result.items()) { selection ->
                screenManager.push(RideGetherCarWaitingRouteConfirmScreen(carContext, bridge, selection, stops, destination, "approveRouteProposal") {
                    screenManager.popTo(markerName); if (!destroyed) load()
                })
            })
        }
    }
}

class RideGetherCarProposalSubmitScreen(carContext: CarContext, private val bridge: CarRuntimeBridge,
    selectionId: String, private val title: String, private val finished: () -> Unit) : Screen(carContext) {
    private val action = CarRuntimeAction.create("proposeRoute", mapOf("selectionId" to selectionId))
    private var message: String? = null
    private var busy = false
    override fun onGetTemplate(): Template = MessageTemplate.Builder(message ?: title).setHeaderAction(Action.BACK)
        .addAction(Action.Builder().setTitle(if (busy) "Sending" else "Send request").setOnClickListener {
            if (!busy) { busy = true; invalidate(); bridge.execute(action) { result ->
                busy = false
                if (result.errorCode == null) finished() else { message = RideGetherCarInputPolicy.failureMessage(result.errorCode); invalidate() }
            } }
        }.build()).addAction(Action.Builder().setTitle("Cancel").setOnClickListener { screenManager.pop() }.build()).build()
}

internal enum class ActiveRouteScreenStage { SEARCH, ROUTES, CONFIRM }
internal enum class ActiveRouteBackAction { CLOSE, SEARCH, ROUTES, WAIT }

internal object ActiveRouteBackPolicy {
    fun action(stage: ActiveRouteScreenStage, isLoading: Boolean): ActiveRouteBackAction =
        when {
            stage == ActiveRouteScreenStage.CONFIRM && isLoading -> ActiveRouteBackAction.WAIT
            stage == ActiveRouteScreenStage.CONFIRM -> ActiveRouteBackAction.ROUTES
            stage == ActiveRouteScreenStage.ROUTES -> ActiveRouteBackAction.SEARCH
            else -> ActiveRouteBackAction.CLOSE
        }
}

class RideGetherCarActiveRouteScreen(
    carContext: CarContext,
    private val runtimeBridge: CarRuntimeBridge,
    private val isStopSearch: Boolean = false,
    private val onRouteApplied: (() -> Unit)? = null,
) : Screen(carContext) {
    private var stage = ActiveRouteScreenStage.SEARCH
    private var suggestions: List<Map<*, *>> = emptyList()
    private var routes: List<Map<*, *>> = emptyList()
    private var currentDestinationName =
        runtimeBridge.latestSnapshot().ride?.destinationName ?: "Current destination"
    private var selectedRouteId: String? = null
    private var selectedRouteTitle: String? = null
    private var destinationName = currentDestinationName
    private var stopName: String? = null
    private var pendingAction: CarRuntimeAction? = null
    private var isRetryable = false
    private var isLoading = false
    private var message: String? = null
    private val requests = RideGetherCarRequestRevision()

    init {
        carContext.onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = goBack()
        })
    }

    private fun goBack() {
        val action = ActiveRouteBackPolicy.action(stage, isLoading)
        if (action == ActiveRouteBackAction.WAIT) return
        requests.next()
        isLoading = false
        pendingAction = null
        isRetryable = false
        message = null
        when (action) {
            ActiveRouteBackAction.CLOSE -> screenManager.pop()
            ActiveRouteBackAction.SEARCH -> { stage = ActiveRouteScreenStage.SEARCH; invalidate() }
            ActiveRouteBackAction.ROUTES -> { stage = ActiveRouteScreenStage.ROUTES; invalidate() }
            ActiveRouteBackAction.WAIT -> Unit
        }
    }

    override fun onGetTemplate(): Template =
        when (stage) {
            ActiveRouteScreenStage.SEARCH -> searchTemplate()
            ActiveRouteScreenStage.ROUTES -> routeTemplate()
            ActiveRouteScreenStage.CONFIRM -> confirmTemplate()
        }

    private fun searchTemplate(): Template {
        val builder = SearchTemplate.Builder(
            object : SearchTemplate.SearchCallback {
                override fun onSearchSubmitted(searchText: String) {
                    search(searchText)
                }
            },
        )
            .setHeaderAction(Action.BACK)
            .setSearchHint(if (isStopSearch) "Search along route" else "Search a new destination")
            .setShowKeyboardByDefault(false)
        if (isLoading) {
            builder.setLoading(true)
        } else {
            val list = ItemList.Builder()
            if (!isStopSearch) {
                list.addItem(Row.Builder().setTitle("Route requests").setOnClickListener { screenManager.push(RideGetherCarProposalScreen(carContext, runtimeBridge)) }.build())
                list.addItem(
                    Row.Builder()
                        .setTitle("Search along route")
                        .setOnClickListener {
                            screenManager.push(RideGetherCarActiveRouteScreen(carContext, runtimeBridge, true, onRouteApplied))
                        }
                        .build(),
                )
                list.addItem(
                Row.Builder()
                    .setTitle("Find alternatives to current destination")
                    .addText(currentDestinationName)
                    .setOnClickListener { previewCurrentDestination() }
                    .build(),
                    )
                    }
            if (suggestions.isEmpty() && message != null) {
                list.addItem(Row.Builder().setTitle(message!!).build())
            } else {
                RideGetherCarInputPolicy.activeRouteSuggestions(suggestions, if (isStopSearch) 0 else 3).forEach { item ->
                    val id = item["id"] as? String ?: return@forEach
                    val title = item["title"] as? String ?: return@forEach
                    list.addItem(
                        Row.Builder()
                            .setTitle(title)
                            .setOnClickListener { previewDestination(id) }
                            .build(),
                    )
                }
            }
            builder.setItemList(list.build())
        }
        return builder.build()
    }

    private fun routeTemplate(): Template {
        val list = ItemList.Builder()
        if (routes.isEmpty()) {
            list.addItem(Row.Builder().setTitle(message ?: "No routes found").build())
        } else {
            routes.take(5).forEach { item ->
                val id = item["id"] as? String ?: return@forEach
                val title = item["title"] as? String ?: return@forEach
                list.addItem(
                    Row.Builder()
                        .setTitle(title)
                        .addText(stopName?.let { "Via $it to $destinationName" } ?: destinationName)
                        .setOnClickListener {
                            selectedRouteId = id
                            selectedRouteTitle = title
                            pendingAction = null
                            isRetryable = false
                            message = null
                            stage = ActiveRouteScreenStage.CONFIRM
                            invalidate()
                        }
                        .build(),
                )
            }
        }
        return ListTemplate.Builder()
            .setHeader(
                Header.Builder()
                    .setStartHeaderAction(Action.BACK)
                    .setTitle("Choose a route")
                    .build(),
            )
            .setSingleList(list.build())
            .build()
    }

    private fun confirmTemplate(): Template {
        val prompt = message
            ?: if (stopName != null) "Add $stopName before $destinationName for the group? ${selectedRouteTitle ?: ""}"
            else "Use ${selectedRouteTitle ?: "this route"} to $destinationName for the group?"
        val retry = pendingAction != null && isRetryable
        return MessageTemplate.Builder(prompt)
            .setHeader(
                Header.Builder()
                    .setStartHeaderAction(Action.BACK)
                    .setTitle("Confirm group route")
                    .build(),
            )
            .addAction(
                Action.Builder()
                    .setTitle(
                        when {
                            isLoading -> "Updating"
                            retry -> "Retry"
                            message != null -> "Choose another route"
                            else -> "Use this route"
                        },
                    )
                    .setOnClickListener {
                        when {
                            isLoading -> Unit
                            retry -> applyRoute()
                            message != null -> returnToSearch()
                            else -> applyRoute()
                        }
                    }
                    .build(),
            )
            .addAction(
                Action.Builder()
                    .setTitle("Cancel")
                    .setOnClickListener { goBack() }
                    .build(),
            )
            .build()
    }

    private fun search(value: String) {
        val request = requests.next()
        val query = value.trim()
        if (query.isEmpty() || query.length > 100) {
            isLoading = false
            message = "Enter a shorter destination search."
            suggestions = emptyList()
            invalidate()
            return
        }
        isLoading = true
        message = null
        suggestions = emptyList()
        invalidate()
        runtimeBridge.execute(
            CarRuntimeAction.create(if (isStopSearch) "searchAlongRoutePlaces" else "searchActiveRoutePlaces", mapOf("query" to query)),
        ) { result ->
            if (!requests.isCurrent(request)) return@execute
            isLoading = false
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            suggestions = result.items()
            if (result.errorCode == null && suggestions.isEmpty()) {
                message = if (isStopSearch) "No places found along the route." else "No destinations found. Try another search."
            }
            invalidate()
        }
    }

    private fun previewCurrentDestination() = preview(
        CarRuntimeAction.create("previewActiveRoute", emptyMap()),
    )

    private fun previewDestination(selectionId: String) = preview(
        CarRuntimeAction.create(
            if (isStopSearch) "previewActiveRouteForStop" else "previewActiveRouteForDestination",
            mapOf("selectionId" to selectionId),
        ),
    )

    private fun preview(action: CarRuntimeAction) {
        val request = requests.next()
        isLoading = true
        message = null
        routes = emptyList()
        invalidate()
        runtimeBridge.execute(action) { result ->
            if (!requests.isCurrent(request)) return@execute
            isLoading = false
            val data = result.value?.get("data") as? Map<*, *>
            destinationName = data?.get("destinationName") as? String
                ?: currentDestinationName
            stopName = data?.get("stopName") as? String
            routes = result.items()
            message = result.errorCode?.let(RideGetherCarInputPolicy::failureMessage)
            if (result.errorCode == null && routes.isEmpty()) {
                message = "No routes found. Search for another destination."
            }
            stage = ActiveRouteScreenStage.ROUTES
            invalidate()
        }
    }

    private fun applyRoute() {
        val selectionId = selectedRouteId ?: return
        val action = pendingAction ?: CarRuntimeAction.create(
            "replaceActiveRoute",
            mapOf("selectionId" to selectionId),
        ).also { pendingAction = it }
        isLoading = true
        message = null
        invalidate()
        runtimeBridge.execute(action) { result ->
            isLoading = false
            if (result.errorCode == null) {
                if (onRouteApplied != null) onRouteApplied.invoke() else screenManager.pop()
            } else {
                Log.w("RideGetherCarRoute", "Route replacement failed: ${result.errorCode}")
                isRetryable = result.value?.get("retryable") as? Boolean ?: false
                message = RideGetherCarInputPolicy.failureMessage(result.errorCode)
                if (!isRetryable) pendingAction = null
                invalidate()
            }
        }
    }

    private fun returnToSearch() {
        requests.next()
        stage = ActiveRouteScreenStage.SEARCH
        routes = emptyList()
        pendingAction = null
        message = null
        invalidate()
    }
}

private fun CarRuntimeCallResult.items(): List<Map<*, *>> =
    ((value?.get("data") as? Map<*, *>)?.get("items") as? List<*>)
        ?.mapNotNull { it as? Map<*, *> }
        ?.take(5)
        .orEmpty()
