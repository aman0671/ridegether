package app.ridegether.ridegether_v2.auto

import androidx.car.app.model.CarIcon
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RideGetherCarDirectInputTest {
    @Test
    fun `route back returns through each stage and waits for an in-flight update`() {
        assertEquals(ActiveRouteBackAction.CLOSE, ActiveRouteBackPolicy.action(ActiveRouteScreenStage.SEARCH, false))
        assertEquals(ActiveRouteBackAction.SEARCH, ActiveRouteBackPolicy.action(ActiveRouteScreenStage.ROUTES, false))
        assertEquals(ActiveRouteBackAction.ROUTES, ActiveRouteBackPolicy.action(ActiveRouteScreenStage.CONFIRM, false))
        assertEquals(ActiveRouteBackAction.WAIT, ActiveRouteBackPolicy.action(ActiveRouteScreenStage.CONFIRM, true))
    }
    @Test
    fun `join QR uses the pane image area and retains loading and error states`() {
        val ready = RideGetherCarJoinQrTemplate.build(false, "Ready", "ABCD-1234", CarIcon.APP_ICON)
        assertSame(CarIcon.APP_ICON, ready.pane.image)
        assertEquals(1, ready.pane.rows.size)
        assertTrue(RideGetherCarJoinQrTemplate.build(true, "Preparing", null, null).pane.isLoading)
        val failed = RideGetherCarJoinQrTemplate.build(false, "QR unavailable", "ABCD-1234", null)
        assertNull(failed.pane.image)
        assertEquals(2, failed.pane.rows.size)
    }

    @Test
    fun `join QR sharing is leader-only before start or after all riders reach a stop`() {
        assertTrue(RideGetherCarInputPolicy.canShowWaitingOptions("leader", "waiting"))
        assertFalse(RideGetherCarInputPolicy.canShowWaitingOptions("member", "waiting"))
        assertFalse(RideGetherCarInputPolicy.canShowWaitingOptions("leader", "active"))
        assertTrue(RideGetherCarInputPolicy.canShareJoinQr("leader", "waiting", null, 0, 1))
        assertTrue(RideGetherCarInputPolicy.canShareJoinQr("leader", "active", "waiting", 2, 2))
        assertFalse(RideGetherCarInputPolicy.canShareJoinQr("member", "waiting", null, 0, 2))
        assertFalse(RideGetherCarInputPolicy.canShareJoinQr("leader", "active", "enRoute", 1, 2))
        assertFalse(RideGetherCarInputPolicy.canShareJoinQr("leader", "active", "waiting", 1, 2))
    }

    @Test
    fun `join QR bitmap rejects nonsquare and oversized module payloads`() {
        assertNull(RideGetherCarJoinQrCode.iconFromModules(listOf(listOf(true, false))))
        assertNull(RideGetherCarJoinQrCode.iconFromModules(List(58) { List(58) { true } }))
        assertTrue(RideGetherCarJoinQrCode.isValidModules(List(33) { List(33) { cell -> cell % 2 == 0 } }))
    }

    @Test
    fun `planned dwell fails closed until the server deadline and permits its boundary`() {
        val deadline = "2026-12-06T00:05:00Z"
        val timestamp = java.time.Instant.parse(deadline).toEpochMilli()
        assertFalse(RideGetherCarInputPolicy.dwellComplete(300, null, timestamp))
        assertFalse(RideGetherCarInputPolicy.dwellComplete(300, "invalid", timestamp))
        assertFalse(RideGetherCarInputPolicy.dwellComplete(300, deadline, timestamp - 1))
        assertTrue(RideGetherCarInputPolicy.dwellComplete(300, deadline, timestamp))
        assertTrue(RideGetherCarInputPolicy.dwellComplete(0, null, timestamp))
    }

    @Test
    fun `waiting stop editor is leader only and paginates eight stops in bounded rows`() {
        assertTrue(RideGetherCarInputPolicy.canEditWaitingStops("leader", "waiting", true))
        assertFalse(RideGetherCarInputPolicy.canEditWaitingStops("member", "waiting", true))
        assertFalse(RideGetherCarInputPolicy.canEditWaitingStops("leader", "active", true))
        assertFalse(RideGetherCarInputPolicy.canEditWaitingStops("leader", "waiting", false))
        assertEquals(listOf(0, 1, 2, 3), RideGetherCarInputPolicy.waitingStopIndices(8, 0).toList())
        assertEquals(listOf(4, 5, 6, 7), RideGetherCarInputPolicy.waitingStopIndices(8, 1).toList())
        assertTrue(RideGetherCarInputPolicy.waitingStopIndices(8, 2).isEmpty())
    }

    @Test
    fun `route polyline decoding produces map coordinates`() {
        val points = CarRoutePolyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")

        assertEquals(3, points.size)
        assertEquals(38.5, points[0].latitude, 0.00001)
        assertEquals(-120.2, points[0].longitude, 0.00001)
        assertEquals(40.7, points[1].latitude, 0.00001)
        assertEquals(-120.95, points[1].longitude, 0.00001)
        assertEquals(43.252, points[2].latitude, 0.00001)
        assertEquals(-126.453, points[2].longitude, 0.00001)
    }

    @Test
    fun `group resume requires every active member arrival`() {
        assertFalse(RideGetherCarInputPolicy.canResumeGroupStop("waiting", 1, 2))
        assertFalse(RideGetherCarInputPolicy.canResumeGroupStop("enRoute", 2, 2))
        assertTrue(RideGetherCarInputPolicy.canResumeGroupStop("waiting", 2, 2))
        assertFalse(RideGetherCarInputPolicy.canResumeGroupStop("waiting", 0, 0))
        assertEquals("resume", RideGetherCarInputPolicy.groupStopAction("waiting"))
        assertEquals("skip", RideGetherCarInputPolicy.groupStopAction("enRoute"))
    }

    @Test
    fun `active route search leaves room for the current destination action`() {
        val suggestions = listOf("one", "two", "three", "four", "five")

        assertEquals(
            listOf("one", "two", "three", "four"),
            RideGetherCarInputPolicy.activeRouteSuggestions(suggestions),
        )
        assertEquals(listOf("one", "two", "three"), RideGetherCarInputPolicy.activeRouteSuggestions(suggestions, 2))
        assertEquals(suggestions, RideGetherCarInputPolicy.activeRouteSuggestions(suggestions, 0))
    }

    @Test
    fun `only the latest request can update a search screen`() {
        val requests = RideGetherCarRequestRevision()
        val older = requests.next()
        val newer = requests.next()

        assertFalse(requests.isCurrent(older))
        assertTrue(requests.isCurrent(newer))
        requests.next()
        assertFalse(requests.isCurrent(newer))
    }

    @Test
    fun `ride codes normalize separators and case before validation`() {
        assertEquals("ABCD1234", RideGetherCarInputPolicy.normalizeRideCode("abcd-1234"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD123"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD12345"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD!234"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD/1234"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD\n1234"))
        assertNull(RideGetherCarInputPolicy.normalizeRideCode("ABCD_1234"))
    }

    @Test
    fun `display names are trimmed bounded and reject control characters`() {
        assertEquals("Rider One", RideGetherCarInputPolicy.displayName("  Rider One  "))
        assertNull(RideGetherCarInputPolicy.displayName(""))
        assertNull(RideGetherCarInputPolicy.displayName("x".repeat(33)))
        assertNull(RideGetherCarInputPolicy.displayName("Rider\nOne"))
    }

    @Test
    fun `car-facing failures use safe user messages`() {
        assertEquals(
            "Complete setup on phone",
            RideGetherCarInputPolicy.failureMessage("phone_setup_required"),
        )
        assertEquals(
            "Could not complete the request. Try again.",
            RideGetherCarInputPolicy.failureMessage("unexpected_backend_detail"),
        )
        assertEquals(
            "The group route changed. Preview routes again.",
            RideGetherCarInputPolicy.failureMessage("route_version_mismatch"),
        )
        assertEquals(
            "Stop progress changed. Preview routes again.",
            RideGetherCarInputPolicy.failureMessage("stop_progress_changed"),
        )
        assertEquals(
            "Route changes with stops are temporarily unavailable.",
            RideGetherCarInputPolicy.failureMessage("route_proof_unavailable"),
        )
        assertEquals(
            "Resume or skip the stop before changing the route.",
            RideGetherCarInputPolicy.failureMessage("stop_waiting"),
        )
        assertEquals(
            "Finish the previous ride setup first.",
            RideGetherCarInputPolicy.failureMessage("operation_in_progress"),
        )
        assertEquals(
            "Finish your current ride first.",
            RideGetherCarInputPolicy.failureMessage("action_not_available"),
        )
        assertEquals(
            "Ride setup changed. Start again.",
            RideGetherCarInputPolicy.failureMessage("draft_changed"),
        )
    }
}
