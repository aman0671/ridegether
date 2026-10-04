package app.ridegether.ridegether_v2.integrity

import android.content.Context
import android.content.pm.PackageManager
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.StandardIntegrityManager
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenProvider
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Reusable bridge to the Play Integrity Standard API. Per Google's guidance the
 * token *provider* is prepared once (not per request) and reused; a request
 * failure drops the cached provider and re-warms it for next time instead of
 * preparing a fresh one on every call. Never blocks or throws into Dart — a
 * missing/failed token always resolves to `null`, since Phase 6 is observe-only.
 */
class IntegrityBridge(context: Context) {
    private val appContext = context.applicationContext
    private val manager: StandardIntegrityManager by lazy {
        IntegrityManagerFactory.createStandard(appContext)
    }
    @Volatile private var tokenProvider: StandardIntegrityTokenProvider? = null
    @Volatile private var preparing: Boolean = false

    companion object {
        private const val CHANNEL_NAME = "app.ridegether.mobile/integrity"
        private const val META_DATA_CLOUD_PROJECT_NUMBER =
            "ridegether.playIntegrityCloudProjectNumber"
        @Volatile private var instance: IntegrityBridge? = null
        @Volatile private var installedMessenger: BinaryMessenger? = null

        @Synchronized
        fun install(context: Context, messenger: BinaryMessenger): IntegrityBridge {
            if (messenger === installedMessenger) return requireNotNull(instance)
            val bridge = IntegrityBridge(context)
            bridge.warmUp()
            MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestToken" -> {
                        val requestHash = call.argument<String>("requestHash")
                        if (requestHash.isNullOrEmpty()) {
                            result.error("invalid_request_hash", "requestHash is required.", null)
                        } else {
                            bridge.requestToken(requestHash, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            installedMessenger = messenger
            instance = bridge
            return bridge
        }
    }

    private fun cloudProjectNumber(): Long? = try {
        val appInfo = appContext.packageManager.getApplicationInfo(
            appContext.packageName,
            PackageManager.GET_META_DATA,
        )
        appInfo.metaData?.getString(META_DATA_CLOUD_PROJECT_NUMBER)
            ?.toLongOrNull()
            ?.takeIf { it > 0 }
    } catch (_: Exception) {
        null
    }

    private fun warmUp() {
        if (preparing || tokenProvider != null) return
        val cloudProjectNumber = cloudProjectNumber() ?: return
        preparing = true
        val request = PrepareIntegrityTokenRequest.builder()
            .setCloudProjectNumber(cloudProjectNumber)
            .build()
        manager.prepareIntegrityToken(request)
            .addOnSuccessListener { provider ->
                tokenProvider = provider
                preparing = false
            }
            .addOnFailureListener {
                preparing = false
            }
    }

    private fun requestToken(requestHash: String, result: MethodChannel.Result) {
        val provider = tokenProvider
        if (provider == null) {
            // Not warmed up yet (missing config, still preparing, or prep failed).
            // Never block the caller on this; try warming for next time.
            warmUp()
            result.success(null)
            return
        }
        val tokenRequest = StandardIntegrityTokenRequest.builder()
            .setRequestHash(requestHash)
            .build()
        provider.request(tokenRequest)
            .addOnSuccessListener { response -> result.success(response.token()) }
            .addOnFailureListener {
                // The provider can become invalid over time; drop and re-warm it
                // rather than preparing a fresh one inline for this request.
                tokenProvider = null
                warmUp()
                result.success(null)
            }
    }
}
