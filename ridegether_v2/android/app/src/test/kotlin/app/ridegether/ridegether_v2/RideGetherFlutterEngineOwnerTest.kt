package app.ridegether.ridegether_v2

import java.io.File
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class RideGetherFlutterEngineOwnerTest {
    @Test
    fun `concurrent phone and car requests create and initialize one runtime`() {
        val created = AtomicInteger()
        val plugins = AtomicInteger()
        val bridges = AtomicInteger()
        val executions = AtomicInteger()
        val caches = AtomicInteger()
        val runtime = Any()
        val owner =
            SingleApplicationRuntime(
                factory = {
                    created.incrementAndGet()
                    runtime
                },
                registerGeneratedPlugins = { plugins.incrementAndGet() },
                registerApplicationBridges = { bridges.incrementAndGet() },
                executeEntrypoint = { executions.incrementAndGet() },
                cache = { caches.incrementAndGet() },
            )
        val start = CountDownLatch(1)
        val executor = Executors.newFixedThreadPool(8)
        val results = Collections.synchronizedList(mutableListOf<Any>())

        repeat(16) {
            executor.submit {
                start.await()
                results += owner.getOrCreate()
            }
        }
        start.countDown()
        executor.shutdown()
        executor.awaitTermination(5, TimeUnit.SECONDS)

        assertEquals(16, results.size)
        results.forEach { assertSame(runtime, it) }
        assertEquals(1, created.get())
        assertEquals(1, plugins.get())
        assertEquals(1, bridges.get())
        assertEquals(1, executions.get())
        assertEquals(1, caches.get())
    }

    @Test
    fun `startup failure is latched and never creates a fallback runtime`() {
        val creations = AtomicInteger()
        val owner =
            SingleApplicationRuntime(
                factory = {
                    creations.incrementAndGet()
                    Any()
                },
                registerGeneratedPlugins = {},
                registerApplicationBridges = { error("bridge failed") },
                executeEntrypoint = {},
                cache = {},
            )

        assertThrows(IllegalStateException::class.java) { owner.getOrCreate() }
        assertThrows(IllegalStateException::class.java) { owner.getOrCreate() }
        assertEquals(1, creations.get())
    }

    @Test
    fun `engine cache identifier is fixed and private to RideGether`() {
        assertEquals("ridegether.application.engine", RideGetherFlutterEngineOwner.CACHE_ID)
    }

    @Test
    fun `application creates the owner lazily without crashing process startup`() {
        val source =
            File("src/main/kotlin/app/ridegether/ridegether_v2/RideGetherApplication.kt")
                .readText()

        val ownerAssignment =
            Regex.escape("flutterEngineOwner = RideGetherFlutterEngineOwner(this)").toRegex()
        assertEquals(1, ownerAssignment.findAll(source).count())
        assertEquals(0, "flutterEngineOwner.getOrCreate()".toRegex().findAll(source).count())
    }
}
