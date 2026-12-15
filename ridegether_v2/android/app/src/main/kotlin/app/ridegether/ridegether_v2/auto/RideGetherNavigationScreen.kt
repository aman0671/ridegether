package app.ridegether.ridegether_v2.auto

import android.graphics.Color
import android.content.Context
import android.app.Application
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.Alert
import androidx.car.app.model.CarIcon
import androidx.car.app.model.CarText
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
import androidx.car.app.model.Header
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.TravelEstimate
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.Observer
import app.ridegether.ridegether_v2.R
import app.ridegether.ridegether_v2.alerts.RideAlertBridge
import com.google.android.gms.maps.CameraUpdateFactory
import com.google.android.gms.maps.model.LatLngBounds
import com.google.android.gms.maps.model.Marker
import com.google.android.gms.maps.model.MarkerOptions
import com.google.android.gms.maps.model.Polyline
import com.google.android.gms.maps.model.PolylineOptions
import com.google.android.libraries.mapsplatform.turnbyturn.model.NavInfo
import com.google.android.libraries.navigation.AudioGuidanceSettings
import com.google.android.libraries.navigation.NavigationApi
import com.google.android.libraries.navigation.Navigator
import com.google.android.libraries.navigation.NavigationUpdatesOptions
import com.google.maps.flutter.navigation.AndroidAutoBaseScreen
import com.google.maps.flutter.navigation.GoogleNavigatorInitializationState
import com.google.maps.flutter.navigation.GoogleMapsNavigatorHolder
import java.util.TimeZone
import java.util.concurrent.TimeUnit

/** The single shared guidance screen: existing Navigation SDK map plus four driver-safe actions. */
class RideGetherNavigationScreen(carContext: CarContext) : AndroidAutoBaseScreen(carContext) {
    private val navigationMarker = "navigation-${java.util.UUID.randomUUID()}"
    private var latestNavInfo: RideGetherNavInfo? = null
    private var navigationAudioMuted = true
    private var navigationEnded = false
    private var hostNavigationStarted = false
    private var destroyed = false
    private var activeSosAlertId: Int? = null
    private var activeSosRenderKey: CarSosAlertRenderKey? = null
    private var activeMessageEventId: String? = null
    private var observedAlertBridge: RideAlertBridge? = null
    private var drawnRouteIdentity: Int? = null
    private var canonicalRouteLine: Polyline? = null
    private var routeOriginMarker: Marker? = null
    private var routeDestinationMarker: Marker? = null
    private val runtimeSnapshotObserver: (NativeCarRuntimeSnapshot) -> Unit = {
        if (!destroyed) {
            drawCanonicalRoute()
            invalidate()
        }
    }
    private val navigationManager = carContext.getCarService(NavigationManager::class.java)
    private val navigationManagerCallback =
        object : NavigationManagerCallback {
            override fun onStopNavigation() {
                stopCoordinator.requestStop()
            }
        }
    private val stopCoordinator =
        RideGetherNavigationStopCoordinator(
            stopLocally = ::endNavigationLocally,
            notifyHostEnded = ::notifyHostNavigationEnded,
            dispatchEnd = { dispatch(mapOf("type" to "endNavigation")) },
            exitCar = { carContext.finishCarApp() },
        )
    private val messageHistory = RideGetherMessageHistory()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val carSosObserver: (Map<String, Any?>?) -> Unit = { presentation ->
        if (!destroyed) showCurrentSos(presentation)
    }
    private val carMessageObserver: (Map<String, Any?>) -> Unit = { presentation ->
        if (!destroyed) showCurrentMessage(presentation)
    }

    private val navInfoObserver = Observer<NavInfo> { navInfo ->
        if (navigationEnded) return@Observer
        latestNavInfo = navInfo.toRideGetherNavInfo()
        invalidate()
    }
    private val initializationListener =
        object : NavigationApi.NavigatorListener {
            override fun onNavigatorReady(newNavigator: Navigator) {
                if (!destroyed) {
                    registerTurnByTurnFeed()
                }
            }

            override fun onError(@NavigationApi.ErrorCode errorCode: Int) = Unit
        }

    init {
        setMarker(navigationMarker)
        GoogleMapsNavigatorHolder.addNavInfoObserver(navInfoObserver)
        CarRuntimeBridge.current()?.addObserver(runtimeSnapshotObserver)
        if (GoogleMapsNavigatorHolder.getInitializationState() == GoogleNavigatorInitializationState.INITIALIZED) {
            registerTurnByTurnFeed()
        } else {
            GoogleMapsNavigatorHolder.addInitializationCallback(initializationListener)
        }
        lifecycle.addObserver(
            object : DefaultLifecycleObserver {
                override fun onStart(owner: LifecycleOwner) {
                    attachCarSosObserver()
                    if (!hostNavigationStarted && !navigationEnded) {
                        navigationManager.setNavigationManagerCallback(navigationManagerCallback)
                        navigationManager.navigationStarted()
                        hostNavigationStarted = true
                    }
                }

                override fun onStop(owner: LifecycleOwner) {
                    detachCarSosObserver()
                }

                override fun onDestroy(owner: LifecycleOwner) {
                    destroyed = true
                    CarRuntimeBridge.current()?.removeObserver(runtimeSnapshotObserver)
                    detachCarSosObserver()
                    notifyHostNavigationEnded()
                    navigationManager.clearNavigationManagerCallback()
                    GoogleMapsNavigatorHolder.removeNavInfoObserver(navInfoObserver)
                    GoogleMapsNavigatorHolder.unregisterTurnByTurnService()
                }
            }
        )
    }

    override fun onGetTemplate(): Template {
        drawCanonicalRoute()
        val groupStop = currentGroupStop()
        val leaderCanControlStop = groupStop != null && groupStop.first.role == "leader"
        val builder =
            NavigationTemplate.Builder()
                .setActionStrip(
                    buildActionStrip(
                        icons =
                            mapOf(
                                RideGetherAutoAction.SOS to
                                    iconFor(carContext, android.R.drawable.ic_dialog_alert),
                                RideGetherAutoAction.MESSAGE to
                                    iconFor(carContext, android.R.drawable.ic_dialog_email),
                                RideGetherAutoAction.TOGGLE_AUDIO to
                                    iconFor(
                                        carContext,
                                        if (navigationAudioMuted) {
                                            R.drawable.ic_navigation_audio_muted
                                        } else {
                                            R.drawable.ic_navigation_audio_on
                                        },
                                    ),
                                RideGetherAutoAction.RIDE_OPTIONS to
                                    iconFor(
                                        carContext,
                                        android.R.drawable.ic_menu_manage,
                                    ),
                            ),
                        navigationAudioMuted = navigationAudioMuted,
                        carApiLevel = carContext.carAppApiLevel,
                        onSos = {
                            screenManager.push(
                                RideGetherSosConfirmScreen(carContext) {
                                    dispatch(mapOf("type" to "requestSos"))
                                },
                            )
                        },
                        onMessage = ::showMessageScreen,
                        onToggleAudio = {
                            val muted = toggleNavigationAudio()
                            dispatch(
                                mapOf(
                                    "type" to "setNavigationAudioMuted",
                                    "muted" to muted,
                                ),
                            )
                        },
                        onRideOptions = {
                            val ride = CarRuntimeBridge.current()?.latestSnapshot()?.ride
                            screenManager.push(
                                RideGetherRideOptionsScreen(
                                    carContext,
                                    options = RideGetherRideOptionsSpec.actions(
                                        canChangeRoute = shouldShowRouteChange(groupStop),
                                        canManageStop = leaderCanControlStop,
                                        isLeader = ride?.role == "leader",
                                    ),
                                    onAction = { action ->
                                        when (action) {
                                            RideGetherRideOption.ROUTE -> {
                                                val bridge = CarRuntimeBridge.current()
                                                if (bridge != null && shouldShowRouteChange(currentGroupStop())) {
                                                    screenManager.push(
                                                        if (bridge.latestSnapshot().ride?.role == "leader") RideGetherCarActiveRouteScreen(carContext, bridge, onRouteApplied = { screenManager.popTo(navigationMarker) })
                                                        else RideGetherCarProposalScreen(carContext, bridge),
                                                    )
                                                }
                                            }
                                            RideGetherRideOption.GROUP_STOP -> {
                                                val bridge = CarRuntimeBridge.current()
                                                if (bridge != null && currentGroupStop()?.first?.role == "leader") {
                                                    screenManager.push(RideGetherCarStopManagementScreen(carContext, bridge))
                                                }
                                            }
                                            RideGetherRideOption.MESSAGE -> showMessageScreen()
                                            RideGetherRideOption.END_NAVIGATION -> stopCoordinator.requestStop()
                                        }
                                    },
                                ),
                            )
                        },
                    ),
                )
                .setMapActionStrip(
                    buildMapActionStrip(
                        icons =
                            mapOf(
                                RideGetherMapAction.ZOOM_OUT to iconFor(carContext, R.drawable.ic_zoom_out),
                                RideGetherMapAction.ZOOM_IN to iconFor(carContext, R.drawable.ic_zoom_in),
                                RideGetherMapAction.CHANGE_ROUTE to
                                    iconFor(carContext, android.R.drawable.ic_menu_directions),
                                RideGetherMapAction.GROUP_STOP to
                                    iconFor(
                                        carContext,
                                        if (groupStop?.first?.routeProgressStatus == "waiting") {
                                            android.R.drawable.ic_media_play
                                        } else {
                                            android.R.drawable.ic_media_next
                                        },
                                    ),
                            ),
                        showRouteChange = shouldShowRouteChange(groupStop),
                        showGroupStop = leaderCanControlStop,
                        carApiLevel = carContext.carAppApiLevel,
                        onGroupStop = {
                            CarRuntimeBridge.current()?.let { bridge ->
                                screenManager.push(
                                    RideGetherCarStopManagementScreen(carContext, bridge),
                                )
                            }
                        },
                        onZoomOut = { mGoogleMap?.animateCamera(CameraUpdateFactory.zoomOut()) },
                        onZoomIn = { mGoogleMap?.animateCamera(CameraUpdateFactory.zoomIn()) },
                        onChangeRoute = {
                            CarRuntimeBridge.current()?.let { bridge ->
                                screenManager.push(
                                    if (bridge.latestSnapshot().ride?.role == "leader") RideGetherCarActiveRouteScreen(carContext, bridge)
                                    else RideGetherCarProposalScreen(carContext, bridge),
                                )
                            }
                        },
                    ),
                )
        if (groupStop?.first?.routeProgressStatus == "waiting" &&
            groupStop.first.currentMemberArrived
        ) {
            val stopName = groupStop.second
            val ride = groupStop.first
            val arrivalSummary = "${ride.arrivedMemberCount}/${ride.memberCount} riders arrived"
            builder.setNavigationInfo(
                RoutingInfo.Builder()
                    .setCurrentStep(
                        Step.Builder("Waiting at $stopName • $arrivalSummary").build(),
                        Distance.create(0.0, Distance.UNIT_METERS),
                    )
                    .build(),
            )
        } else {
            AndroidAutoNavInfoMapper.routingInfo(latestNavInfo)?.let { routing ->
                val arrivalSummary = groupStop
                    ?.takeIf { it.first.routeProgressStatus == "waiting" }
                    ?.let { " • ${it.first.arrivedMemberCount}/${it.first.memberCount} riders arrived" }
                    .orEmpty()
                builder.setNavigationInfo(
                    RoutingInfo.Builder()
                        .setCurrentStep(
                            Step.Builder(routing.maneuverText + arrivalSummary).build(),
                            distanceFor(routing.distanceMeters, routing.distanceIsKilometers),
                        )
                        .build(),
                )
            }
            AndroidAutoNavInfoMapper.travelEstimate(latestNavInfo)?.let { estimate ->
                val arrivalAt =
                    DateTimeWithZone.create(
                        System.currentTimeMillis() +
                            TimeUnit.SECONDS.toMillis(estimate.remainingTimeSeconds),
                        TimeZone.getDefault(),
                    )
                builder.setDestinationTravelEstimate(
                    TravelEstimate.Builder(
                        distanceFor(
                            estimate.remainingDistanceMeters,
                            estimate.remainingDistanceIsKilometers,
                        ),
                        arrivalAt,
                    )
                        .setRemainingTimeSeconds(estimate.remainingTimeSeconds)
                        .build(),
                )
            }
        }
        return builder.build()
    }

    private fun drawCanonicalRoute() {
        val ride = CarRuntimeBridge.current()?.latestSnapshot()?.ride ?: return
        val points = ride.routePoints
        val map = mGoogleMap ?: return
        if (points.size < 2) return
        val identity = 31 * (ride.routeVersion ?: 0) + points.hashCode()
        if (identity == drawnRouteIdentity) return

        canonicalRouteLine?.remove()
        routeOriginMarker?.remove()
        routeDestinationMarker?.remove()
        canonicalRouteLine = map.addPolyline(
            PolylineOptions().addAll(points).color(Color.rgb(25, 115, 232)).width(13f),
        )
        routeOriginMarker = map.addMarker(MarkerOptions().position(points.first()).title("Start"))
        routeDestinationMarker = map.addMarker(
            MarkerOptions().position(points.last()).title(ride.destinationName),
        )
        val bounds = LatLngBounds.builder().apply { points.forEach(::include) }.build()
        runCatching { map.animateCamera(CameraUpdateFactory.newLatLngBounds(bounds, 72)) }
        drawnRouteIdentity = identity
    }

    private fun currentGroupStop(): Pair<NativeRideState, String>? {
        val ride = CarRuntimeBridge.current()?.latestSnapshot()?.ride ?: return null
        if (ride.rideStatus != "active") return null
        val stopIndex = ride.nextStopIndex ?: return null
        if (ride.routeVersion == null || stopIndex !in ride.waypointNames.indices) return null
        return ride to ride.waypointNames[stopIndex]
    }

    private fun shouldShowRouteChange(groupStop: Pair<NativeRideState, String>?): Boolean {
        val ride = CarRuntimeBridge.current()?.latestSnapshot()?.ride ?: return false
        return ride.rideStatus == "active" && !(groupStop != null && groupStop.first.role == "leader")
    }

    private fun distanceFor(meters: Long, isKilometers: Boolean): Distance =
        Distance.create(
            if (isKilometers) meters / 1000.0 else meters.toDouble(),
            if (isKilometers) Distance.UNIT_KILOMETERS else Distance.UNIT_METERS,
        )

    private fun dispatch(action: Map<String, Any?>) {
        RideAlertBridge.current()?.dispatchAction(action)
    }

    private fun showMessageScreen() {
        screenManager.push(
            RideGetherMessageScreen(
                carContext,
                history = messageHistory,
                onPresetSelected = { code ->
                    dispatch(mapOf("type" to "selectPreset", "presetCode" to code))
                },
                onCustomRequested = { RideGetherVoiceReplyPrompt.show(carContext) },
            ),
        )
    }

    private fun attachCarSosObserver() {
        val bridge = RideAlertBridge.current() ?: return
        if (observedAlertBridge === bridge) return
        detachCarSosObserver()
        observedAlertBridge = bridge
        bridge.addCarSosObserver(carSosObserver)
        bridge.addCarMessageObserver(carMessageObserver)
    }

    private fun detachCarSosObserver() {
        observedAlertBridge?.removeCarSosObserver(carSosObserver)
        observedAlertBridge?.removeCarMessageObserver(carMessageObserver)
        observedAlertBridge = null
    }

    private fun showCurrentMessage(presentation: Map<*, *>) {
        val eventId = presentation["eventId"] as? String ?: return
        if (activeMessageEventId == eventId) return
        val alert = buildMessageAlert(presentation) ?: return
        runCatching {
            carContext.getCarService(AppManager::class.java).showAlert(alert)
        }.onSuccess {
            activeMessageEventId = eventId
            Log.d("RideGetherCarMessage", "showAlert=success")
        }.onFailure { error ->
            Log.e(
                "RideGetherCarMessage",
                "showAlert=failure type=${error.javaClass.simpleName} message=${error.message}",
            )
        }
    }

    private fun showCurrentSos(presentation: Map<*, *>?) {
        val appManager = carContext.getCarService(AppManager::class.java)
        if (presentation == null) {
            activeSosAlertId?.let(appManager::dismissAlert)
            activeSosAlertId = null
            activeSosRenderKey = null
            return
        }
        val renderKey = sosAlertRenderKey(presentation) ?: return
        if (activeSosRenderKey == renderKey) return
        val eventId = renderKey.eventId
        val nextAlertId = sosAlertId(eventId)
        if (activeSosAlertId != nextAlertId) {
            activeSosAlertId?.let(appManager::dismissAlert)
        }
        runCatching {
            appManager.showAlert(buildSosAlert(presentation))
            activeSosAlertId = nextAlertId
            activeSosRenderKey = renderKey
        }
    }

    private fun dismissSos(eventId: String) {
        val alertId = sosAlertId(eventId)
        carContext.getCarService(AppManager::class.java).dismissAlert(alertId)
        if (activeSosAlertId == alertId) {
            activeSosAlertId = null
            activeSosRenderKey = null
        }
    }

    private fun toggleNavigationAudio(): Boolean {
        val muted = !navigationAudioMuted
        navigationAudioMuted = muted
        invalidate()
        GoogleMapsNavigatorHolder.getNavigator()?.let { navigator ->
            applyNavigationAudio(navigator, muted)
        }
        return muted
    }

    private fun endNavigationLocally() {
        navigationEnded = true
        latestNavInfo = null
        invalidate()
        runCatching { GoogleMapsNavigatorHolder.getNavigator()?.stopGuidance() }
    }

    private fun notifyHostNavigationEnded() {
        if (!hostNavigationStarted) return
        navigationManager.navigationEnded()
        hostNavigationStarted = false
    }

    private fun applyNavigationAudio(navigator: Navigator, muted: Boolean) {
        navigator.setAudioGuidanceSettings(
            AudioGuidanceSettings.builder()
                .setGuidanceMode(
                    if (muted) {
                        AudioGuidanceSettings.GuidanceMode.SILENT
                    } else {
                        AudioGuidanceSettings.GuidanceMode.VOICE_ALERTS_AND_GUIDANCE
                    }
                )
                .build()
        )
    }

    /** Custom events sent from Flutter via `sendCustomNavigationAutoEvent`. */
    override fun onCustomNavigationAutoEventFromFlutter(event: String, data: Any) {
        val map = data as? Map<*, *> ?: return
        when (event) {
            "showSos" -> showCurrentSos(map)
            "resolveSos" -> {
                val eventId = map["eventId"] as? String ?: return
                dismissSos(eventId)
            }
            "showMessage" -> showCurrentMessage(map)
            "syncMessages" -> {
                val messages = map["messages"] as? List<*> ?: return
                val nextMessages = messages.mapNotNull { raw ->
                    val message = raw as? Map<*, *> ?: return@mapNotNull null
                    val eventId = message["eventId"] as? String ?: return@mapNotNull null
                    val sender = message["sender"] as? String ?: "Rider"
                    val text = message["text"] as? String ?: return@mapNotNull null
                    RideGetherCarMessage(eventId, sender, text)
                }
                mainHandler.post {
                    if (!destroyed) messageHistory.replace(nextMessages)
                }
            }
            "navigationAudioState" -> {
                navigationAudioMuted = map["muted"] as? Boolean ?: return
                GoogleMapsNavigatorHolder.getNavigator()?.let { navigator ->
                    applyNavigationAudio(navigator, navigationAudioMuted)
                }
                invalidate()
            }
        }
    }

    private fun registerTurnByTurnFeed() {
        GoogleMapsNavigatorHolder.registerTurnByTurnService(
            carContext.applicationContext as Application,
            1,
            NavigationUpdatesOptions.GeneratedStepImagesType.NONE,
        )
    }

    private fun buildSosAlert(map: Map<*, *>): Alert {
        val eventId = map["eventId"] as? String ?: ""
        val senderName = map["senderName"] as? String ?: "Rider"
        val isOwn = map["isOwn"] as? Boolean ?: false
        val acknowledged = map["acknowledged"] as? Boolean ?: false
        val pendingSync = map["pendingSync"] as? Boolean ?: false
        val locationLabel = map["locationLabel"] as? String ?: ""
        val routeLabel = map["routeLabel"] as? String ?: ""
        val syncError = map["syncError"] as? String
        val subtitle =
            syncError
                ?: if (pendingSync) "Acknowledged — waiting to sync" else "$routeLabel • $locationLabel"
        val builder =
            Alert.Builder(
                    sosAlertId(eventId),
                    CarText.create(if (isOwn) "SOS sent to your ride" else "SOS — $senderName"),
                    Alert.DURATION_SHOW_INDEFINITELY.toLong(),
                )
                .setSubtitle(CarText.create(subtitle))
        if (!isOwn) {
            builder.addAction(
                    Action.Builder()
                        .setTitle("Show rider")
                        .setOnClickListener {
                            RideAlertBridge.current()
                                ?.dispatchAction(mapOf("type" to "showRider", "eventId" to eventId))
                        }
                        .build()
                )
        }
        if (!isOwn && !acknowledged) {
            builder.addAction(
                Action.Builder()
                    .setTitle("Acknowledge")
                    .setOnClickListener {
                        RideAlertBridge.current()
                            ?.dispatchAction(mapOf("type" to "acknowledge", "eventId" to eventId))
                    }
                    .build()
            )
        }
        return builder.build()
    }

    private fun sosAlertId(eventId: String): Int = eventId.hashCode()

    companion object {
        /** Builds the real, host-facing action strip from the pure [RideGetherActionStripSpec]. */
        fun buildActionStrip(
            icons: Map<RideGetherAutoAction, CarIcon?>,
            navigationAudioMuted: Boolean,
            carApiLevel: Int,
            onSos: () -> Unit,
            onMessage: () -> Unit,
            onToggleAudio: () -> Unit,
            onRideOptions: () -> Unit,
        ): ActionStrip {
            val callbacks =
                mapOf(
                    RideGetherAutoAction.SOS to onSos,
                    RideGetherAutoAction.MESSAGE to onMessage,
                    RideGetherAutoAction.TOGGLE_AUDIO to onToggleAudio,
                    RideGetherAutoAction.RIDE_OPTIONS to onRideOptions,
                )
            val builder = ActionStrip.Builder()
            for (spec in RideGetherActionStripSpec.actions(navigationAudioMuted)) {
                builder.addAction(
                    Action.Builder()
                        .apply {
                            icons[spec.id]?.let(::setIcon)
                            if (RideGetherActionStripSpec.supportsPersistentActions(carApiLevel)) {
                                setFlags(Action.FLAG_IS_PERSISTENT)
                            }
                        }
                        .setTitle(spec.title)
                        .setOnClickListener(requireNotNull(callbacks[spec.id]))
                        .build()
                )
            }
            return builder.build()
        }

        fun buildMapActionStrip(
            icons: Map<RideGetherMapAction, CarIcon>,
            onZoomOut: () -> Unit,
            onZoomIn: () -> Unit,
            showRouteChange: Boolean = true,
            onChangeRoute: () -> Unit = {},
            showGroupStop: Boolean = false,
            carApiLevel: Int,
            onGroupStop: () -> Unit = {},
        ): ActionStrip {
            val callbacks =
                mapOf(
                    RideGetherMapAction.ZOOM_OUT to onZoomOut,
                    RideGetherMapAction.ZOOM_IN to onZoomIn,
                    RideGetherMapAction.CHANGE_ROUTE to onChangeRoute,
                    RideGetherMapAction.GROUP_STOP to onGroupStop,
                )
            val builder = ActionStrip.Builder()
            for (action in RideGetherMapActionStripSpec.actions(showRouteChange, showGroupStop)) {
                if (action == RideGetherMapAction.PAN) {
                    builder.addAction(Action.PAN)
                } else {
                    builder.addAction(
                        Action.Builder()
                            .setIcon(requireNotNull(icons[action]))
                            .apply {
                                if (RideGetherActionStripSpec.supportsPersistentActions(carApiLevel)) {
                                    setFlags(Action.FLAG_IS_PERSISTENT)
                                }
                            }
                            .setOnClickListener(requireNotNull(callbacks[action]))
                            .build()
                    )
                }
            }
            return builder.build()
        }

        fun buildMessageAlert(map: Map<*, *>): Alert? {
            val eventId = map["eventId"] as? String ?: return null
            val sender = map["sender"] as? String ?: "Rider"
            val text = map["text"] as? String ?: return null
            return Alert.Builder(
                    messageAlertId(eventId),
                    CarText.create(sender),
                    MESSAGE_ALERT_DURATION_MILLIS,
                )
                .setSubtitle(CarText.create(text))
                .build()
        }

        private fun messageAlertId(eventId: String): Int = "message:$eventId".hashCode()

        internal fun sosAlertRenderKey(map: Map<*, *>): CarSosAlertRenderKey? {
            val eventId = map["eventId"] as? String ?: return null
            return CarSosAlertRenderKey(
                eventId = eventId,
                senderName = map["senderName"] as? String ?: "Rider",
                isOwn = map["isOwn"] as? Boolean ?: false,
                acknowledged = map["acknowledged"] as? Boolean ?: false,
                pendingSync = map["pendingSync"] as? Boolean ?: false,
                syncError = map["syncError"] as? String,
            )
        }

        private const val MESSAGE_ALERT_DURATION_MILLIS = 5_000L
    }
}

internal data class CarSosAlertRenderKey(
    val eventId: String,
    val senderName: String,
    val isOwn: Boolean,
    val acknowledged: Boolean,
    val pendingSync: Boolean,
    val syncError: String?,
)

internal class RideGetherNavigationStopCoordinator(
    private val stopLocally: () -> Unit,
    private val notifyHostEnded: () -> Unit,
    private val dispatchEnd: () -> Unit,
    private val exitCar: () -> Unit = {},
) {
    private var stopped = false

    fun requestStop(): Boolean {
        if (stopped) return false
        stopped = true
        stopLocally()
        notifyHostEnded()
        dispatchEnd()
        exitCar()
        return true
    }
}

/** One of the four driver-safe navigation-template actions. */
enum class RideGetherAutoAction { SOS, MESSAGE, TOGGLE_AUDIO, RIDE_OPTIONS }

data class RideGetherAutoActionSpec(val id: RideGetherAutoAction, val title: String)

/** Pure action order/titles, independently testable without any androidx.car.app types. */
object RideGetherActionStripSpec {
    fun supportsPersistentActions(carApiLevel: Int): Boolean = carApiLevel >= 5

    fun actions(navigationAudioMuted: Boolean): List<RideGetherAutoActionSpec> =
        buildList {
            add(RideGetherAutoActionSpec(RideGetherAutoAction.SOS, "SOS"))
            add(RideGetherAutoActionSpec(RideGetherAutoAction.RIDE_OPTIONS, "Options"))
            add(RideGetherAutoActionSpec(
                RideGetherAutoAction.TOGGLE_AUDIO,
                if (navigationAudioMuted) "Unmute" else "Mute",
            ))
            add(RideGetherAutoActionSpec(RideGetherAutoAction.MESSAGE, "Message"))
        }
}

internal enum class RideGetherRideOption { ROUTE, GROUP_STOP, MESSAGE, END_NAVIGATION }

internal data class RideGetherRideOptionSpec(val id: RideGetherRideOption, val title: String)

internal object RideGetherRideOptionsSpec {
    fun actions(canChangeRoute: Boolean, canManageStop: Boolean, isLeader: Boolean): List<RideGetherRideOptionSpec> =
        buildList {
            if (canChangeRoute) {
                add(RideGetherRideOptionSpec(
                    RideGetherRideOption.ROUTE,
                    if (isLeader) "Change route or destination" else "Suggest route or destination",
                ))
            }
            if (canManageStop) add(RideGetherRideOptionSpec(RideGetherRideOption.GROUP_STOP, "Manage group stop"))
            add(RideGetherRideOptionSpec(RideGetherRideOption.MESSAGE, "Message"))
            add(RideGetherRideOptionSpec(RideGetherRideOption.END_NAVIGATION, "End navigation"))
        }
}

internal class RideGetherRideOptionsScreen(
    carContext: CarContext,
    private val options: List<RideGetherRideOptionSpec>,
    private val onAction: (RideGetherRideOption) -> Unit,
) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        options.forEach { option ->
            list.addItem(Row.Builder().setTitle(option.title).setOnClickListener { onAction(option.id) }.build())
        }
        return ListTemplate.Builder()
            .setHeader(Header.Builder().setStartHeaderAction(Action.BACK).setTitle("Ride options").build())
            .setSingleList(list.build())
            .build()
    }
}

enum class RideGetherMapAction { PAN, ZOOM_OUT, ZOOM_IN, CHANGE_ROUTE, GROUP_STOP }

object RideGetherMapActionStripSpec {
    fun actions(
        showRouteChange: Boolean = true,
        showGroupStop: Boolean = false,
    ): List<RideGetherMapAction> =
        buildList {
            add(RideGetherMapAction.PAN)
            add(RideGetherMapAction.ZOOM_OUT)
            add(RideGetherMapAction.ZOOM_IN)
            if (showGroupStop) {
                add(RideGetherMapAction.GROUP_STOP)
            } else if (showRouteChange) {
                add(RideGetherMapAction.CHANGE_ROUTE)
            }
        }
}

private fun iconFor(context: Context, resId: Int): CarIcon =
    CarIcon.Builder(IconCompat.createWithResource(context, resId)).build()

private fun NavInfo.toRideGetherNavInfo(): RideGetherNavInfo =
    RideGetherNavInfo(
        hasCurrentStep = currentStep != null,
        maneuverText = currentStep?.fullInstructionText ?: "",
        distanceToStepMeters = distanceToCurrentStepMeters?.toLong(),
        distanceToDestinationMeters = distanceToNextDestinationMeters?.toLong(),
        etaSeconds = timeToNextDestinationSeconds?.toLong(),
    )
