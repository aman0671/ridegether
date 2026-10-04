package app.ridegether.ridegether_v2

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.content.Intent
import android.net.Uri
import androidx.core.content.ContextCompat
import app.ridegether.ridegether_v2.alerts.RideAlertBridge
import app.ridegether.ridegether_v2.alerts.RideAlertForegroundReadiness
import app.ridegether.ridegether_v2.alerts.RideAlertService
import app.ridegether.ridegether_v2.alerts.RideAlertStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var externalLinkChannel: MethodChannel? = null
    private var diagnosticsChannel: MethodChannel? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        (context.applicationContext as RideGetherApplication).flutterEngineOwner.getOrCreate()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onStart() {
        super.onStart()
        RideAlertForegroundReadiness.activityVisible = true
    }

    override fun onStop() {
        RideAlertForegroundReadiness.activityVisible = false
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        installExternalLinkChannel(flutterEngine)
        consumeShowRiderIntent(intent, RideAlertBridge.current())
        diagnosticsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.ridegether.mobile/navigation_diagnostics",
        ).also { channel -> channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getRuntimeDiagnostics" -> result.success(runtimeDiagnostics())
                "recordNavigationStage" -> {
                    if (!isDebuggable()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val stage = call.argument<String>("stage")
                    if (stage.isNullOrBlank()) {
                        result.error("invalid_stage", "A navigation stage is required.", null)
                    } else {
                        getSharedPreferences(DIAGNOSTICS_PREFERENCES, Context.MODE_PRIVATE)
                            .edit()
                            .putString(LAST_STAGE_KEY, stage)
                            .putLong(LAST_STAGE_TIME_KEY, System.currentTimeMillis())
                            .commit()
                        result.success(null)
                    }
                }
                "getPreviousNavigationExit" -> result.success(previousNavigationExit())
                else -> result.notImplemented()
            }
        } }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        externalLinkChannel?.setMethodCallHandler(null)
        diagnosticsChannel?.setMethodCallHandler(null)
        externalLinkChannel = null
        diagnosticsChannel = null
    }

    private fun installExternalLinkChannel(flutterEngine: FlutterEngine) {
        externalLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.ridegether.mobile/external_links",
        ).also { channel -> channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openExternal" -> {
                    val value = call.argument<String>("url")
                    val uri = value?.let(Uri::parse)

                    if (
                        uri == null ||
                        (uri.scheme != "https" && uri.scheme != "http")
                    ) {
                        result.error("invalid_url", "A valid HTTP(S) URL is required.", null)
                        return@setMethodCallHandler
                    }

                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                        result.success(true)
                    } catch (error: Exception) {
                        result.error(
                            "open_failed",
                            "No application could open this link.",
                            error.javaClass.simpleName,
                        )
                    }
                }
                else -> result.notImplemented()
            }
        } }
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        consumeShowRiderIntent(intent, RideAlertBridge.current())
    }

    private fun consumeShowRiderIntent(intent: Intent?, bridge: RideAlertBridge?) {
        if (intent?.action != RideAlertService.ACTION_SHOW_RIDER) return
        val eventId = intent.getStringExtra(RideAlertService.EXTRA_EVENT_ID) ?: return
        val rideId = intent.getStringExtra(RideAlertService.EXTRA_RIDE_ID).orEmpty()
        val payload = mapOf("type" to "showRider", "eventId" to eventId, "rideId" to rideId)
        if (bridge != null) {
            bridge.dispatchAction(payload)
        } else {
            RideAlertStore(this).pendingShowRiderJson =
                org.json.JSONObject().put("eventId", eventId).put("rideId", rideId).toString()
        }
        intent.action = null
    }

    private fun runtimeDiagnostics(): Map<String, Any?> {
        val backgroundGranted =
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                true
            } else {
                isGranted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            }

        return mapOf(
            "packageName" to applicationContext.packageName,
            "fineLocationGranted" to isGranted(Manifest.permission.ACCESS_FINE_LOCATION),
            "coarseLocationGranted" to isGranted(Manifest.permission.ACCESS_COARSE_LOCATION),
            "backgroundLocationGranted" to backgroundGranted,
            "androidSdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun previousNavigationExit(): Map<String, Any?>? {
        if (!isDebuggable()) return null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val preferences = getSharedPreferences(DIAGNOSTICS_PREFERENCES, Context.MODE_PRIVATE)
        val stage = preferences.getString(LAST_STAGE_KEY, null) ?: return null
        val stageTime = preferences.getLong(LAST_STAGE_TIME_KEY, 0L)
        val uncaughtExceptionTime = preferences.getLong(UNCAUGHT_EXCEPTION_TIME_KEY, 0L)
        val uncaughtException = if (uncaughtExceptionTime >= stageTime) {
            preferences.getString(UNCAUGHT_EXCEPTION_KEY, null)
        } else {
            null
        }
        val activityManager = getSystemService(ActivityManager::class.java)
        val exit = activityManager
            .getHistoricalProcessExitReasons(packageName, 0, 5)
            .firstOrNull { it.timestamp >= stageTime && isAbnormalExit(it.reason) }
            ?: return null

        val trace = try {
            exit.traceInputStream?.use { input ->
                val bytes = ByteArray(MAX_TRACE_BYTES)
                val length = input.read(bytes)
                if (length > 0) String(bytes, 0, length, Charsets.UTF_8) else null
            }
        } catch (_: Throwable) {
            null
        }

        return mapOf(
            "reason" to exitReasonName(exit.reason),
            "reasonCode" to exit.reason,
            "status" to exit.status,
            "description" to exit.description,
            "timestamp" to exit.timestamp,
            "lastNavigationStage" to stage,
            "uncaughtException" to uncaughtException,
            "trace" to trace,
        )
    }

    private fun isGranted(permission: String): Boolean =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun isDebuggable(): Boolean =
        applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    private fun isAbnormalExit(reason: Int): Boolean =
        reason == ApplicationExitInfo.REASON_CRASH ||
            reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
            reason == ApplicationExitInfo.REASON_ANR ||
            reason == ApplicationExitInfo.REASON_INITIALIZATION_FAILURE

    private fun exitReasonName(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        else -> "UNKNOWN_$reason"
    }

    companion object {
        private const val DIAGNOSTICS_PREFERENCES = "navigation_diagnostics"
        private const val LAST_STAGE_KEY = "last_navigation_stage"
        private const val LAST_STAGE_TIME_KEY = "last_navigation_stage_time"
        private const val UNCAUGHT_EXCEPTION_KEY = "last_uncaught_exception"
        private const val UNCAUGHT_EXCEPTION_TIME_KEY = "last_uncaught_exception_time"
        private const val MAX_TRACE_BYTES = 16 * 1024
    }
}
