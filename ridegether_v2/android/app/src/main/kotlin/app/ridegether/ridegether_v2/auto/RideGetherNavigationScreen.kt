package app.ridegether.ridegether_v2.auto

import android.content.Context
import android.app.Application
import android.util.Log
import androidx.car.app.AppManager
import androidx.car.app.CarContext
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.Alert
import androidx.car.app.model.CarIcon
import androidx.car.app.model.CarText
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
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
    private var latestNavInfo: RideGetherNavInfo? = null
    private var navigationAudioMuted = true
    private var navigationEnded = false
    private var hostNavigationStarted = false
    private var destroyed = false
    private var activeSosAlertId: Int? = null
    private var activeSosRenderKey: CarSosAlertRenderKey? = null
    private var activeMessageEventId: String? = null
    private var observedAlertBridge: RideAlertBridge? = null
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
        )
    private val messageHistory = mutableListOf<RideGetherCarMessage>()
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
                    applyNavigationAudio(newNavigator, navigationAudioMuted)
                    registerTurnByTurnFeed()
                }
            }

            override fun onError(@NavigationApi.ErrorCode errorCode: Int) = Unit
        }

    init {
        GoogleMapsNavigatorHolder.addNavInfoObserver(navInfoObserver)
        if (GoogleMapsNavigatorHolder.getInitializationState() == GoogleNavigatorInitializationState.INITIALIZED) {
            registerTurnByTurnFeed()
        } else {
            GoogleMapsNavigatorHolder.addInitializationCallback(initializationListener)
        }
        lifecycle.addObserver(
            object : DefaultLifecycleObserver {
                override fun onStart(owner: LifecycleOwner) {
                    attachCarSosObserver()
                    navigationManager.setNavigationManagerCallback(navigationManagerCallback)
                    if (!hostNavigationStarted && !navigationEnded) {
                        navigationManager.navigationStarted()
                        hostNavigationStarted = true
                    }
                }

                override fun onStop(owner: LifecycleOwner) {
                    detachCarSosObserver()
                    navigationManager.clearNavigationManagerCallback()
                }

                override fun onDestroy(owner: LifecycleOwner) {
                    destroyed = true
                    detachCarSosObserver()
                    navigationManager.clearNavigationManagerCallback()
                    notifyHostNavigationEnded()
                    GoogleMapsNavigatorHolder.removeNavInfoObserver(navInfoObserver)
                    GoogleMapsNavigatorHolder.unregisterTurnByTurnService()
                }
            }
        )
    }

    override fun onGetTemplate(): Template {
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
                                RideGetherAutoAction.END_NAVIGATION to
                                    iconFor(
                                        carContext,
                                        android.R.drawable.ic_menu_close_clear_cancel,
                                    ),
                            ),
                        navigationAudioMuted = navigationAudioMuted,
                        onSos = {
                            screenManager.push(
                                RideGetherSosConfirmScreen(carContext) {
                                    dispatch(mapOf("type" to "requestSos"))
                                }
                            )
                        },
                        onMessage = {
                            screenManager.push(
                                RideGetherMessageScreen(
                                    carContext,
                                    messages = messageHistory.toList(),
                                    onPresetSelected = { code ->
                                        dispatch(mapOf("type" to "selectPreset", "presetCode" to code))
                                    },
                                    onCustomRequested = { RideGetherVoiceReplyPrompt.show(carContext) },
                                )
                            )
                        },
                        onToggleAudio = {
                            val muted = toggleNavigationAudio()
                            dispatch(
                                mapOf(
                                    "type" to "setNavigationAudioMuted",
                                    "muted" to muted,
                                )
                            )
                        },
                        onEndNavigation = {
                            stopCoordinator.requestStop()
                        },
                    )
                )
                .setMapActionStrip(
                    buildMapActionStrip(
                        icons =
                            mapOf(
                                RideGetherMapAction.ZOOM_OUT to
                                    iconFor(carContext, R.drawable.ic_zoom_out),
                                RideGetherMapAction.ZOOM_IN to
                                    iconFor(carContext, R.drawable.ic_zoom_in),
                            ),
                        onZoomOut = {
                            mGoogleMap?.animateCamera(CameraUpdateFactory.zoomOut())
                        },
                        onZoomIn = {
                            mGoogleMap?.animateCamera(CameraUpdateFactory.zoomIn())
                        },
                    )
                )
        AndroidAutoNavInfoMapper.routingInfo(latestNavInfo)?.let { routing ->
            builder.setNavigationInfo(
                RoutingInfo.Builder()
                    .setCurrentStep(
                        Step.Builder(routing.maneuverText).build(),
                        distanceFor(routing.distanceMeters, routing.distanceIsKilometers),
                    )
                    .build()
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
                    .build()
            )
        }
        return builder.build()
    }

    private fun distanceFor(meters: Long, isKilometers: Boolean): Distance =
        Distance.create(
            if (isKilometers) meters / 1000.0 else meters.toDouble(),
            if (isKilometers) Distance.UNIT_KILOMETERS else Distance.UNIT_METERS,
        )

    private fun dispatch(action: Map<String, Any?>) {
        RideAlertBridge.current()?.dispatchAction(action)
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
                messageHistory.clear()
                messages.mapNotNullTo(messageHistory) { raw ->
                    val message = raw as? Map<*, *> ?: return@mapNotNullTo null
                    val eventId = message["eventId"] as? String ?: return@mapNotNullTo null
                    val sender = message["sender"] as? String ?: "Rider"
                    val text = message["text"] as? String ?: return@mapNotNullTo null
                    RideGetherCarMessage(eventId, sender, text)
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
            onSos: () -> Unit,
            onMessage: () -> Unit,
            onToggleAudio: () -> Unit,
            onEndNavigation: () -> Unit,
        ): ActionStrip {
            val callbacks =
                mapOf(
                    RideGetherAutoAction.SOS to onSos,
                    RideGetherAutoAction.MESSAGE to onMessage,
                    RideGetherAutoAction.TOGGLE_AUDIO to onToggleAudio,
                    RideGetherAutoAction.END_NAVIGATION to onEndNavigation,
                )
            val builder = ActionStrip.Builder()
            for (spec in RideGetherActionStripSpec.actions(navigationAudioMuted)) {
                builder.addAction(
                    Action.Builder()
                        .apply { icons[spec.id]?.let(::setIcon) }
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
        ): ActionStrip {
            val callbacks =
                mapOf(
                    RideGetherMapAction.ZOOM_OUT to onZoomOut,
                    RideGetherMapAction.ZOOM_IN to onZoomIn,
                )
            val builder = ActionStrip.Builder()
            for (action in RideGetherMapActionStripSpec.actions) {
                if (action == RideGetherMapAction.PAN) {
                    builder.addAction(Action.PAN)
                } else {
                    builder.addAction(
                        Action.Builder()
                            .setIcon(requireNotNull(icons[action]))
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
) {
    private var stopped = false

    fun requestStop(): Boolean {
        if (stopped) return false
        stopped = true
        stopLocally()
        notifyHostEnded()
        dispatchEnd()
        return true
    }
}

/** One of the four driver-safe navigation-template actions. */
enum class RideGetherAutoAction { SOS, MESSAGE, TOGGLE_AUDIO, END_NAVIGATION }

data class RideGetherAutoActionSpec(val id: RideGetherAutoAction, val title: String)

/** Pure action order/titles, independently testable without any androidx.car.app types. */
object RideGetherActionStripSpec {
    /** SOS, Message, mute/unmute, End navigation — exact order required by the design spec. */
    fun actions(navigationAudioMuted: Boolean): List<RideGetherAutoActionSpec> =
        listOf(
            RideGetherAutoActionSpec(RideGetherAutoAction.SOS, "SOS"),
            RideGetherAutoActionSpec(RideGetherAutoAction.MESSAGE, "Message"),
            RideGetherAutoActionSpec(
                RideGetherAutoAction.TOGGLE_AUDIO,
                if (navigationAudioMuted) "Unmute" else "Mute",
            ),
            RideGetherAutoActionSpec(RideGetherAutoAction.END_NAVIGATION, "End navigation"),
        )
}

enum class RideGetherMapAction { PAN, ZOOM_OUT, ZOOM_IN }

object RideGetherMapActionStripSpec {
    val actions =
        listOf(
            RideGetherMapAction.PAN,
            RideGetherMapAction.ZOOM_OUT,
            RideGetherMapAction.ZOOM_IN,
        )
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
