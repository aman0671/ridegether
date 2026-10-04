package app.ridegether.ridegether_v2.auto

import org.junit.Assert.assertEquals
import org.junit.Test

class RideGetherCarScreenRouterTest {
    @Test
    fun `transient refreshes retain exactly one flow screen`() {
        val stack = FakeCanonicalCarStack()
        val router = RideGetherCarScreenRouter(stack)

        router.reconcile(snapshot("none"))
        router.reconcile(snapshot("none", runtimeStatus = "restoring"))
        router.reconcile(snapshot("none"))

        assertEquals(listOf("flow"), stack.screens)
    }

    @Test
    fun `active state creates one canonical navigation screen without duplicates`() {
        val stack = FakeCanonicalCarStack()
        val router = RideGetherCarScreenRouter(stack)

        router.reconcile(snapshot("none"))
        router.reconcile(snapshot("active"))
        router.reconcile(snapshot("active"))

        assertEquals(listOf("flow", "navigation"), stack.screens)
        assertEquals(1, stack.navigationShows)
    }

    @Test
    fun `waiting state removes navigation and stale confirmation screens`() {
        val stack = FakeCanonicalCarStack(mutableListOf("flow", "confirmation", "navigation"))
        val router = RideGetherCarScreenRouter(stack)

        router.reconcile(snapshot("waiting"))

        assertEquals(listOf("flow"), stack.screens)
    }

    @Test
    fun `back from active can expose only current flow root`() {
        val stack = FakeCanonicalCarStack()
        val router = RideGetherCarScreenRouter(stack)

        router.reconcile(snapshot("none"))
        router.reconcile(snapshot("active"))
        stack.back()

        assertEquals(listOf("flow"), stack.screens)
    }

    private fun snapshot(rideStatus: String, runtimeStatus: String = "ready") =
        NativeCarRuntimeSnapshot(
            revision = 1,
            runtimeStatus = runtimeStatus,
            authStatus = "anonymous",
            rideStatus = rideStatus,
            availableActions = emptyList(),
        )
}

private class FakeCanonicalCarStack(
    val screens: MutableList<String> = mutableListOf("flow"),
) : CanonicalCarStack {
    var navigationShows = 0

    override fun showFlow() {
        screens.clear()
        screens += "flow"
    }

    override fun showNavigation() {
        navigationShows++
        screens.clear()
        screens += listOf("flow", "navigation")
    }

    fun back() {
        if (screens.size > 1) screens.removeAt(screens.lastIndex)
    }
}
