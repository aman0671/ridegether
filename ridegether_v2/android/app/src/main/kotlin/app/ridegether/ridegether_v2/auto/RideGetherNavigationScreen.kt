package app.ridegether.ridegether_v2.auto

import android.content.Context
import android.app.Application
import androidx.car.app.AppManager
import androidx.car.app.CarToast
import androidx.car.app.CarContext
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.Alert
import androidx.car.app.model.CarIcon
import androidx.car.app.model.CarText
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
import androidx.car.app.model.Template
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
    private var destroyed = false
    private val messageHistory = mutableListOf<RideGetherCarMessage>()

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
                override fun onDestroy(owner: LifecycleOwner) {
                    destroyed = true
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
                            endNavigation()
                            dispatch(mapOf("type" to "endNavigation"))
                        },
                    )
                )
                .setMapActionStrip(ActionStrip.Builder().addAction(Action.PAN).build())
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

    private fun toggleNavigationAudio(): Boolean {
        val muted = !navigationAudioMuted
        navigationAudioMuted = muted
        invalidate()
        GoogleMapsNavigatorHolder.getNavigator()?.let { navigator ->
            applyNavigationAudio(navigator, muted)
        }
        return muted
    }

    private fun endNavigation() {
        navigationEnded = true
        latestNavInfo = null
        invalidate()
        runCatching { GoogleMapsNavigatorHolder.getNavigator()?.stopGuidance() }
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
        val appManager = carContext.getCarService(AppManager::class.java)
        when (event) {
            "showSos" -> appManager.showAlert(buildSosAlert(map))
            "resolveSos" -> {
                val eventId = map["eventId"] as? String ?: return
                appManager.dismissAlert(sosAlertId(eventId))
            }
            "showMessage" -> {
                val sender = map["sender"] as? String ?: "Rider"
                val text = map["text"] as? String ?: return
                appManager.showToast("$sender: $text", CarToast.LENGTH_LONG)
            }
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
                    CarText.create("SOS — $senderName"),
                    Alert.DURATION_SHOW_INDEFINITELY.toLong(),
                )
                .setSubtitle(CarText.create(subtitle))
                .addAction(
                    Action.Builder()
                        .setTitle("Show rider")
                        .setOnClickListener {
                            RideAlertBridge.current()
                                ?.dispatchAction(mapOf("type" to "showRider", "eventId" to eventId))
                        }
                        .build()
                )
        if (!acknowledged) {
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
