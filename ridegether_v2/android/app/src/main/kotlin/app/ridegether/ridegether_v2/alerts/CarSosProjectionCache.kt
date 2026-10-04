package app.ridegether.ridegether_v2.alerts

/**
 * Process-local, display-only SOS projection for a car screen that attaches
 * after Dart has already restored the active alert. Authentication and ride
 * authority remain in Dart; only the whitelisted presentation fields survive.
 */
internal class CarSosProjectionCache {
    private val presentations = linkedMapOf<String, Map<String, Any?>>()

    @Synchronized
    fun upsert(raw: Map<*, *>): Map<String, Any?>? {
        val eventId = raw["eventId"] as? String ?: return current()
        presentations[eventId] =
            mapOf(
                "eventId" to eventId,
                "senderName" to (raw["senderName"] as? String ?: "Rider"),
                "isOwn" to (raw["isOwn"] as? Boolean ?: false),
                "acknowledged" to (raw["acknowledged"] as? Boolean ?: false),
                "pendingSync" to (raw["pendingSync"] as? Boolean ?: false),
                "locationLabel" to (raw["locationLabel"] as? String ?: ""),
                "routeLabel" to (raw["routeLabel"] as? String ?: ""),
                "syncError" to (raw["syncError"] as? String),
            )
        return current()
    }

    @Synchronized
    fun resolve(eventId: String): Map<String, Any?>? {
        presentations.remove(eventId)
        return current()
    }

    @Synchronized
    fun clear() {
        presentations.clear()
    }

    @Synchronized
    fun restore(stored: Iterable<Map<*, *>>): Map<String, Any?>? {
        presentations.clear()
        stored.forEach(::upsert)
        return current()
    }

    @Synchronized
    fun current(): Map<String, Any?>? =
        presentations.values.firstOrNull {
            it["isOwn"] != true && it["acknowledged"] != true
        } ?: presentations.values.firstOrNull()
}

/** Lifecycle-safe fan-out for the display-only car SOS projection. */
internal class CarSosPresentationObservers {
    private val observers = linkedSetOf<(Map<String, Any?>?) -> Unit>()
    private var hasPublished = false
    private var lastPublished: Map<String, Any?>? = null

    fun add(
        observer: (Map<String, Any?>?) -> Unit,
        current: Map<String, Any?>?,
    ) {
        val added = synchronized(this) {
            if (!hasPublished) {
                lastPublished = current
                hasPublished = true
            }
            observers.add(observer)
        }
        if (added) observer(current)
    }

    @Synchronized
    fun remove(observer: (Map<String, Any?>?) -> Unit) {
        observers.remove(observer)
    }

    fun publish(presentation: Map<String, Any?>?) {
        val snapshot = synchronized(this) {
            if (hasPublished && lastPublished == presentation) return
            lastPublished = presentation
            hasPublished = true
            observers.toList()
        }
        snapshot.forEach { observer -> observer(presentation) }
    }
}

/**
 * Lifecycle-safe live fan-out for ordinary ride messages.
 *
 * Messages are intentionally not cached: a car screen that attaches later
 * must not replay historical chat. Only display-safe fields cross the bridge.
 */
internal class CarMessagePresentationObservers {
    private val observers = linkedSetOf<(Map<String, Any?>) -> Unit>()

    @Synchronized
    fun add(observer: (Map<String, Any?>) -> Unit) {
        observers.add(observer)
    }

    @Synchronized
    fun remove(observer: (Map<String, Any?>) -> Unit) {
        observers.remove(observer)
    }

    fun publish(raw: Map<*, *>): Int {
        val eventId = (raw["eventId"] as? String)?.takeIf(String::isNotBlank) ?: return 0
        val text = raw["text"] as? String ?: return 0
        val presentation =
            mapOf(
                "eventId" to eventId,
                "sender" to (raw["sender"] as? String ?: "Rider"),
                "text" to text,
            )
        val snapshot = synchronized(this) { observers.toList() }
        snapshot.forEach { observer -> observer(presentation) }
        return snapshot.size
    }
}
