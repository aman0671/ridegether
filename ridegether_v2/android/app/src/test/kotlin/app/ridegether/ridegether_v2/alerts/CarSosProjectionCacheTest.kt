package app.ridegether.ridegether_v2.alerts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CarSosProjectionCacheTest {
    @Test
    fun `car message observers receive sanitized live messages without historical replay`() {
        val observers = CarMessagePresentationObservers()
        val firstObserverMessages = mutableListOf<Map<String, Any?>>()
        val secondObserverMessages = mutableListOf<Map<String, Any?>>()
        val firstObserver: (Map<String, Any?>) -> Unit = { firstObserverMessages.add(it) }
        val secondObserver: (Map<String, Any?>) -> Unit = { secondObserverMessages.add(it) }

        assertEquals(
            0,
            observers.publish(
                mapOf(
                    "eventId" to "before-attachment",
                    "sender" to "Rider",
                    "text" to "Do not replay",
                )
            ),
        )
        observers.add(firstObserver)
        assertEquals(
            1,
            observers.publish(
                mapOf(
                    "eventId" to "message-1",
                    "sender" to "Priya",
                    "text" to "First",
                    "accessToken" to "must-not-survive",
                )
            ),
        )
        observers.add(secondObserver)
        assertEquals(
            2,
            observers.publish(
                mapOf(
                    "eventId" to "message-2",
                    "sender" to "Sam",
                    "text" to "Second",
                )
            ),
        )
        observers.remove(firstObserver)
        assertEquals(
            1,
            observers.publish(
                mapOf(
                    "eventId" to "message-3",
                    "sender" to "Lee",
                    "text" to "Third",
                )
            ),
        )

        assertEquals(listOf("message-1", "message-2"), firstObserverMessages.map { it["eventId"] })
        assertEquals(listOf("message-2", "message-3"), secondObserverMessages.map { it["eventId"] })
        assertEquals(setOf("eventId", "sender", "text"), firstObserverMessages.first().keys)
    }

    @Test
    fun `live car observers receive only changed presentations and stop after detach`() {
        val observers = CarSosPresentationObservers()
        val received = mutableListOf<Pair<String?, String?>>()
        val observer: (Map<String, Any?>?) -> Unit = { presentation ->
            received.add(
                (presentation?.get("eventId") as? String) to
                    (presentation?.get("senderName") as? String),
            )
        }

        observers.add(observer, null)
        observers.add(observer, null)
        observers.publish(presentation("first"))
        observers.publish(presentation("first"))
        observers.publish(presentation("first") + ("senderName" to "Updated rider"))
        observers.publish(presentation("replacement"))
        observers.remove(observer)
        observers.publish(null)

        assertEquals(
            listOf(
                null to null,
                "first" to "Rider",
                "first" to "Updated rider",
                "replacement" to "Rider",
            ),
            received,
        )
    }

    @Test
    fun `late car attachment receives the highest priority active SOS`() {
        val cache = CarSosProjectionCache()

        cache.upsert(presentation("own", isOwn = true, acknowledged = false))
        cache.upsert(presentation("acknowledged", isOwn = false, acknowledged = true))
        cache.upsert(presentation("urgent", isOwn = false, acknowledged = false))

        assertEquals("urgent", cache.current()?.get("eventId"))
        cache.resolve("urgent")
        assertEquals("own", cache.current()?.get("eventId"))
        cache.clear()
        assertNull(cache.current())
    }

    @Test
    fun `cache keeps only the safe car presentation fields`() {
        val cache = CarSosProjectionCache()

        cache.upsert(presentation("event-1") + ("accessToken" to "must-not-survive"))

        assertEquals(
            setOf(
                "eventId",
                "senderName",
                "isOwn",
                "acknowledged",
                "pendingSync",
                "locationLabel",
                "routeLabel",
                "syncError",
            ),
            cache.current()?.keys,
        )
    }

    @Test
    fun `late car attachment restores the safe SOS projection from durable native state`() {
        val cache = CarSosProjectionCache()

        cache.restore(
            listOf(presentation("restored") + ("accessToken" to "must-not-survive"))
        )

        assertEquals("restored", cache.current()?.get("eventId"))
        assertEquals(false, cache.current()?.containsKey("accessToken"))
    }

    private fun presentation(
        eventId: String,
        isOwn: Boolean = false,
        acknowledged: Boolean = false,
    ): Map<String, Any?> =
        mapOf(
            "eventId" to eventId,
            "senderName" to "Rider",
            "isOwn" to isOwn,
            "acknowledged" to acknowledged,
            "pendingSync" to false,
            "locationLabel" to "Location available",
            "routeLabel" to "Route available",
            "syncError" to null,
        )
}
