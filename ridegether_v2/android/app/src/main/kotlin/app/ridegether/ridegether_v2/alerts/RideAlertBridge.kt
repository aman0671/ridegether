package app.ridegether.ridegether_v2.alerts

import android.content.Context
import android.content.pm.PackageManager
import android.Manifest
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * MethodChannel/EventChannel bridge between [app.ridegether.ridegether_v2.alerts] and Dart's
 * `RideAlertPlatform`. Actions raised before Flutter subscribes are queued and replayed once.
 */
class RideAlertBridge private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val store = RideAlertStore(context)
    private val carSosProjection = CarSosProjectionCache()
    private val carSosObservers = CarSosPresentationObservers()
    private val carMessageObservers = CarMessagePresentationObservers()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private val pendingActions = mutableListOf<Map<String, Any?>>()

    private fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL_NAME).setMethodCallHandler(this)
        EventChannel(messenger, ACTION_CHANNEL_NAME).setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        eventSink = sink
        store.pendingShowRiderJson?.let { raw ->
            runCatching {
                val stored = JSONObject(raw)
                pendingActions.add(
                    mapOf(
                        "type" to "showRider",
                        "eventId" to stored.getString("eventId"),
                        "rideId" to stored.optString("rideId"),
                    ),
                )
                store.pendingShowRiderJson = null
            }
        }
        val queued = pendingActions.toList()
        pendingActions.clear()
        queued.forEach(sink::success)
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    /** Forwards a native action; queued in-memory until Flutter subscribes. */
    fun dispatchAction(action: Map<String, Any?>) {
        val sink = eventSink
        if (sink == null) {
            pendingActions.add(action)
        } else {
            sink.success(action)
        }
    }

    /** Safe display-only replay for an Android Auto screen that attaches late. */
    fun currentCarSosPresentation(): Map<String, Any?>? =
        carSosProjection.current() ?: carSosProjection.restore(store.carSosPresentations())

    fun addCarSosObserver(observer: (Map<String, Any?>?) -> Unit) {
        carSosObservers.add(observer, currentCarSosPresentation())
    }

    fun removeCarSosObserver(observer: (Map<String, Any?>?) -> Unit) {
        carSosObservers.remove(observer)
    }

    fun addCarMessageObserver(observer: (Map<String, Any?>) -> Unit) {
        carMessageObservers.add(observer)
    }

    fun removeCarMessageObserver(observer: (Map<String, Any?>) -> Unit) {
        carMessageObservers.remove(observer)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "prepareRideRecovery" -> {
                    val rideId = requireNotNull(call.argument<String>("rideId")) { "rideId is required" }
                    val memberId = requireNotNull(call.argument<String>("memberId")) { "memberId is required" }
                    store.rideId = rideId
                    store.memberId = memberId
                    result.success(null)
                }
                "startRide" -> {
                    val rideId = requireNotNull(call.argument<String>("rideId")) { "rideId is required" }
                    val memberId = requireNotNull(call.argument<String>("memberId")) { "memberId is required" }
                    startRideWhenVisible(rideId, memberId, result)
                }
                "stopRide" -> {
                    startService(RideAlertService.intentForStop(context))
                    result.success(null)
                }
                "endRide" -> {
                    if (RideAlertService.isRunning) {
                        context.startService(RideAlertService.intentForEnd(context))
                    }
                    store.clear()
                    carSosProjection.clear()
                    carSosObservers.publish(null)
                    result.success(null)
                }
                "playMessage" -> {
                    val carObserverDeliveryCount =
                        carMessageObservers.publish(
                            mapOf(
                                "eventId" to call.argument<String>("eventId").orEmpty(),
                                "sender" to call.argument<String>("sender").orEmpty(),
                                "text" to call.argument<String>("text").orEmpty(),
                            ),
                        )
                    Log.d(
                        "RideGetherCarMessage",
                        "observerDeliveryCount=$carObserverDeliveryCount",
                    )
                    startService(
                        RideAlertService.intentForPlayMessage(
                            context,
                            call.argument<String>("eventId").orEmpty(),
                            call.argument<String>("sender").orEmpty(),
                            call.argument<String>("text").orEmpty(),
                        ),
                    )
                    result.success(null)
                }
                "activateSos" -> {
                    (call.arguments as? Map<*, *>)?.let { presentation ->
                        carSosObservers.publish(carSosProjection.upsert(presentation))
                    }
                    startService(
                        RideAlertService.intentForSos(context, RideAlertService.ACTION_ACTIVATE, call.arguments as? Map<*, *>),
                    )
                    result.success(null)
                }
                "updateSos" -> {
                    (call.arguments as? Map<*, *>)?.let { presentation ->
                        carSosObservers.publish(carSosProjection.upsert(presentation))
                    }
                    startService(
                        RideAlertService.intentForSos(context, RideAlertService.ACTION_UPDATE, call.arguments as? Map<*, *>),
                    )
                    result.success(null)
                }
                "acknowledgeSosLocally" -> {
                    val eventId = call.argument<String>("eventId").orEmpty()
                    // Durable commit happens synchronously, before the service is even notified.
                    store.addPendingAcknowledgement(
                        RideAlertStore.PendingAck(
                            rideId = call.argument<String>("rideId").orEmpty(),
                            eventId = eventId,
                            memberId = call.argument<String>("memberId").orEmpty(),
                            acknowledgedAtEpochMs = (call.argument<Number>("acknowledgedAtEpochMs") ?: 0).toLong(),
                        ),
                    )
                    startService(RideAlertService.intentForAcknowledge(context, eventId))
                    result.success(null)
                }
                "resolveSos" -> {
                    val eventId = call.argument<String>("eventId").orEmpty()
                    carSosObservers.publish(carSosProjection.resolve(eventId))
                    startService(RideAlertService.intentForResolve(context, eventId))
                    result.success(null)
                }
                "pendingAcknowledgements" ->
                    result.success(
                        store.pendingAcknowledgements.map {
                            mapOf(
                                "rideId" to it.rideId,
                                "eventId" to it.eventId,
                                "memberId" to it.memberId,
                                "acknowledgedAtEpochMs" to it.acknowledgedAtEpochMs,
                            )
                        },
                    )
                "completeAcknowledgement" -> {
                    store.removePendingAcknowledgement(
                        call.argument<String>("eventId").orEmpty(),
                        call.argument<String>("memberId").orEmpty(),
                    )
                    result.success(null)
                }
                "loadSnapshot" -> result.success(store.snapshotJson)
                "recoveryIdentity" ->
                    result.success(
                        store.rideId?.let { rideId ->
                            mapOf("rideId" to rideId, "memberId" to store.memberId)
                        },
                    )
                "saveSnapshot" -> {
                    store.snapshotJson = call.argument<String>("json")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("ride_alert_error", error.message, null)
        }
    }

    private fun startRideWhenVisible(rideId: String, memberId: String, result: MethodChannel.Result) {
        lateinit var timeout: Runnable
        val start: () -> Unit = {
            mainHandler.removeCallbacks(timeout)
            try {
                check(RideAlertForegroundReadiness.activityVisible) {
                    "Ride alerts can only start while RideGether is visible."
                }
                val locationGranted =
                    ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
                        PackageManager.PERMISSION_GRANTED ||
                        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
                        PackageManager.PERMISSION_GRANTED
                check(locationGranted) { "Location permission is required before ride alerts start." }
                store.rideId = rideId
                store.memberId = memberId
                startService(RideAlertService.intentForStart(context, rideId, memberId))
                result.success(null)
            } catch (error: Throwable) {
                result.error("ride_alert_error", error.message, null)
            }
        }
        timeout = Runnable {
            if (RideAlertForegroundReadiness.cancel(start)) {
                result.error("ride_alert_foreground_required", "Open RideGether on the phone to resume alerts.", null)
            }
        }
        if (RideAlertForegroundReadiness.whenVisible(start)) {
            mainHandler.postDelayed(timeout, 5000)
        }
    }

    private fun startService(intent: android.content.Intent) {
        ContextCompat.startForegroundService(context, intent)
    }

    companion object {
        const val METHOD_CHANNEL_NAME = "app.ridegether.mobile/ride_alerts"
        const val ACTION_CHANNEL_NAME = "app.ridegether.mobile/ride_alert_actions"

        @Volatile
        private var instance: RideAlertBridge? = null
        @Volatile
        private var installedMessenger: BinaryMessenger? = null

        /** The currently attached bridge, if any, so the service/receiver/car session can dispatch actions. */
        fun current(): RideAlertBridge? = instance

        @Synchronized
        fun install(context: Context, messenger: BinaryMessenger): RideAlertBridge {
            if (messenger === installedMessenger) return requireNotNull(instance)
            return RideAlertBridge(context.applicationContext).also { bridge ->
                bridge.attach(messenger)
                installedMessenger = messenger
                instance = bridge
            }
        }
    }
}
