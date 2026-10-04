package app.ridegether.ridegether_v2.alerts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class RideAlertReducerTest {
    @Test fun `failed durable acknowledgement cannot reach silence`() {
        var rolledBack = false
        var silenced = false
        assertThrows(IllegalStateException::class.java) {
            DurableAlertWrite.perform(
                commit = { false },
                rollback = { rolledBack = true },
            )
            silenced = true
        }
        assertEquals(true, rolledBack)
        assertEquals(false, silenced)
    }

    @Test fun `message policy deduplicates and suppresses while SOS is active`() {
        assertEquals(true, RideMessagePolicy.consume("m", emptySet(), emptySet()))
        assertEquals(false, RideMessagePolicy.consume("m", setOf("m"), emptySet()))
        assertEquals(false, RideMessagePolicy.consume("m", emptySet(), setOf("sos")))
    }

    @Test fun `recovery excludes locally pending acknowledgements`() {
        assertEquals(setOf("a"), RideAlertRecovery.active(setOf("a", "b"), setOf("b")))
    }

    @Test fun `presentation-only updates retain two simultaneous alarms`() {
        var state = RideAlertReducer.present(emptySet(), "a", true, false)
        state = RideAlertReducer.present(state, "b", true, false)
        state = RideAlertReducer.present(state, "a", false, false)
        assertEquals(setOf("a", "b"), state)
        state = RideAlertReducer.present(state, "b", false, true)
        assertEquals(setOf("a"), state)
        assertEquals(state, RideAlertReducer.present(state, "own", false, false))
    }

    @Test fun `stale presentation cannot restart a durably acknowledged SOS`() {
        val active = RideAlertReducer.present(emptySet(), "a", true, false)

        val reconciled =
            RideAlertReducer.present(
                active = active,
                eventId = "a",
                activate = true,
                acknowledged = false,
                locallyAcknowledged = true,
            )

        assertEquals(emptySet<String>(), reconciled)
    }

    @Test
    fun `alarm remains active until every SOS is acknowledged`() {
        val state = RideAlertReducer.reduce(emptySet(), RideAlertCommand.Activate("a"))
        val two = RideAlertReducer.reduce(state, RideAlertCommand.Activate("b"))
        assertEquals(setOf("a", "b"), two)
        assertEquals(setOf("b"), RideAlertReducer.reduce(two, RideAlertCommand.Acknowledge("a")))
    }

    @Test
    fun `resolving an id removes only that id`() {
        val one = RideAlertReducer.reduce(emptySet(), RideAlertCommand.Activate("a"))
        val two = RideAlertReducer.reduce(one, RideAlertCommand.Activate("b"))
        assertEquals(setOf("b"), RideAlertReducer.reduce(two, RideAlertCommand.Resolve("a")))
    }

    @Test
    fun `acknowledging or resolving an id that is not active is a no-op`() {
        assertEquals(emptySet<String>(), RideAlertReducer.reduce(emptySet(), RideAlertCommand.Acknowledge("a")))
        assertEquals(emptySet<String>(), RideAlertReducer.reduce(emptySet(), RideAlertCommand.Resolve("a")))
    }

    @Test
    fun `activating an already active id does not duplicate it`() {
        val once = RideAlertReducer.reduce(emptySet(), RideAlertCommand.Activate("a"))
        assertEquals(setOf("a"), RideAlertReducer.reduce(once, RideAlertCommand.Activate("a")))
    }

    @Test
    fun `stopping the ride clears every active id`() {
        val one = RideAlertReducer.reduce(emptySet(), RideAlertCommand.Activate("a"))
        val two = RideAlertReducer.reduce(one, RideAlertCommand.Activate("b"))
        assertEquals(emptySet<String>(), RideAlertReducer.reduce(two, RideAlertCommand.StopRide))
    }
}
