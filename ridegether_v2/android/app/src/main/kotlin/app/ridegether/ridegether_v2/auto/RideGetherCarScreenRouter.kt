package app.ridegether.ridegether_v2.auto

import androidx.car.app.CarContext
import androidx.car.app.ScreenManager

internal interface CanonicalCarStack {
    fun showFlow()

    fun showNavigation()
}

internal class RideGetherCarScreenRouter(
    private val stack: CanonicalCarStack,
) {
    private enum class Destination { FLOW, NAVIGATION }

    private var destination: Destination? = null

    fun reconcile(snapshot: NativeCarRuntimeSnapshot) {
        val next =
            if (snapshot.runtimeStatus == "ready" && snapshot.rideStatus == "active") {
                Destination.NAVIGATION
            } else {
                Destination.FLOW
            }
        if (next == destination) return
        destination = next
        when (next) {
            Destination.FLOW -> stack.showFlow()
            Destination.NAVIGATION -> stack.showNavigation()
        }
    }
}

internal class AndroidCanonicalCarStack(
    private val carContext: CarContext,
) : CanonicalCarStack {
    private val screenManager: ScreenManager
        get() = carContext.getCarService(ScreenManager::class.java)

    override fun showFlow() {
        runCatching { screenManager.popToRoot() }
    }

    override fun showNavigation() {
        runCatching {
            screenManager.popToRoot()
            screenManager.push(RideGetherNavigationScreen(carContext))
        }
    }
}
