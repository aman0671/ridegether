package app.ridegether.ridegether_v2.auto

import android.content.pm.ApplicationInfo
import androidx.car.app.CarAppService
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator
import app.ridegether.ridegether_v2.RideGetherApplication

internal class CarRuntimeColdStart(
    private val ensureEngine: () -> Unit,
    private val resolveBridge: () -> CarRuntimeBridge?,
) {
    fun start(): CarRuntimeBridge =
        runCatching {
            ensureEngine()
            requireNotNull(resolveBridge())
        }.getOrElse { CarRuntimeBridge.unavailable() }
}

/** Discoverable navigation-category car app service; attaches [RideGetherCarSession] to the host. */
class RideGetherCarAppService : CarAppService() {
    override fun createHostValidator(): HostValidator {
        val debuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        return hostValidatorOrNull(debuggable)
            ?: HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
    }

    override fun onCreateSession(): Session {
        val rideGetherApplication = application as RideGetherApplication
        val bridge =
            CarRuntimeColdStart(
                ensureEngine = { rideGetherApplication.flutterEngineOwner.getOrCreate() },
                resolveBridge = CarRuntimeBridge::current,
            ).start()
        return RideGetherCarSession(bridge)
    }

    companion object {
        /**
         * Debug builds allow any host for local testing; release returns null so the caller
         * builds the restricted, resource-backed sample allowlist validator (needs a real Context).
         */
        fun hostValidatorOrNull(debuggable: Boolean): HostValidator? =
            if (debuggable) HostValidator.ALLOW_ALL_HOSTS_VALIDATOR else null
    }
}

