package app.ridegether.ridegether_v2.alerts

import android.content.Context
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * MethodChannel/EventChannel bridge between [app.ridegether.ridegether_v2.alerts] and Dart's
 * `RideAlertPlatform`. Actions raised before Flutter subscribes are queued and replayed once.
 */
class RideAlertBridge private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val store = RideAlertStore(context)
    private var eventSink: EventChannel.EventSink? = null
    private val pendingActions = mutableListOf<Map<String, Any?>>()

    private fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, METHOD_CHANNEL_NAME).setMethodCallHandler(this)
        EventChannel(messenger, ACTION_CHANNEL_NAME).setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        eventSink = sink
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

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "startRide" -> {
                    val rideId = requireNotNull(call.argument<String>("rideId")) { "rideId is required" }
                    val memberId = requireNotNull(call.argument<String>("memberId")) { "memberId is required" }
                    store.rideId = rideId
                    store.memberId = memberId
                    startService(RideAlertService.intentForStart(context, rideId, memberId))
                    result.success(null)
                }
                "stopRide" -> {
                    startService(RideAlertService.intentForStop(context))
                    result.success(null)
                }
                "endRide" -> {
                    startService(RideAlertService.intentForEnd(context))
                    store.clear()
                    result.success(null)
                }
                "playMessage" -> {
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
                    startService(
                        RideAlertService.intentForSos(context, RideAlertService.ACTION_ACTIVATE, call.arguments as? Map<*, *>),
                    )
                    result.success(null)
                }
                "updateSos" -> {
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
                    startService(RideAlertService.intentForResolve(context, call.argument<String>("eventId").orEmpty()))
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

    private fun startService(intent: android.content.Intent) {
        ContextCompat.startForegroundService(context, intent)
    }

    companion object {
        const val METHOD_CHANNEL_NAME = "app.ridegether.mobile/ride_alerts"
        const val ACTION_CHANNEL_NAME = "app.ridegether.mobile/ride_alert_actions"

        @Volatile
        private var instance: RideAlertBridge? = null

        /** The currently attached bridge, if any, so the service/receiver/car session can dispatch actions. */
        fun current(): RideAlertBridge? = instance

        fun install(context: Context, messenger: BinaryMessenger): RideAlertBridge {
            val bridge = RideAlertBridge(context.applicationContext)
            bridge.attach(messenger)
            instance = bridge
            return bridge
        }
    }
}
