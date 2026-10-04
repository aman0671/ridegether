package app.ridegether.ridegether_v2.auto

import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

internal class CarRuntimeSessionBinding(
    private val bridge: CarRuntimeBridge,
    private val onSnapshot: (NativeCarRuntimeSnapshot) -> Unit,
) {
    private val observer: (NativeCarRuntimeSnapshot) -> Unit = { onSnapshot(it) }
    private var attached = false

    fun attach() {
        if (attached) return
        attached = true
        bridge.addObserver(observer)
        bridge.refresh()
    }

    fun detach() {
        if (!attached) return
        attached = false
        bridge.removeObserver(observer)
    }
}

/** One session per host connection with one canonical flow root and optional navigation screen. */
class RideGetherCarSession(private val runtimeBridge: CarRuntimeBridge) : Session() {
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreateScreen(intent: Intent): Screen {
        val screen = RideGetherCarFlowScreen(carContext, runtimeBridge)
        val router = RideGetherCarScreenRouter(AndroidCanonicalCarStack(carContext))
        val binding =
            CarRuntimeSessionBinding(runtimeBridge) { snapshot ->
                mainHandler.post {
                    screen.onSnapshot(snapshot)
                    router.reconcile(snapshot)
                }
            }
        lifecycle.addObserver(
            object : DefaultLifecycleObserver {
                override fun onDestroy(owner: LifecycleOwner) {
                    binding.detach()
                }
            }
        )
        binding.attach()
        return screen
    }
}
