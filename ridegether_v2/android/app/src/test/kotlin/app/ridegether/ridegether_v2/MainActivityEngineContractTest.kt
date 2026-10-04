package app.ridegether.ridegether_v2

import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class MainActivityEngineContractTest {
    @Test
    fun `activity recreation keeps the application runtime and initialization exactly once`() {
        val plugins = AtomicInteger()
        val bridges = AtomicInteger()
        val executions = AtomicInteger()
        val runtime = Any()
        val owner =
            SingleApplicationRuntime(
                factory = { runtime },
                registerGeneratedPlugins = { plugins.incrementAndGet() },
                registerApplicationBridges = { bridges.incrementAndGet() },
                executeEntrypoint = { executions.incrementAndGet() },
                cache = {},
            )

        repeat(8) {
            val attached = owner.getOrCreate()
            assertSame(runtime, attached)
            // Destroying this simulated Activity attachment has no engine teardown callback.
        }

        assertEquals(1, plugins.get())
        assertEquals(1, bridges.get())
        assertEquals(1, executions.get())
    }

    @Test
    fun `main activity borrows the application engine and cleans only activity channels`() {
        val source =
            File("src/main/kotlin/app/ridegether/ridegether_v2/MainActivity.kt").readText()

        assertTrue(source.contains("override fun provideFlutterEngine(context: Context)"))
        assertTrue(source.contains("flutterEngineOwner.getOrCreate()"))
        assertTrue(source.contains("override fun shouldDestroyEngineWithHost(): Boolean = false"))
        assertTrue(source.contains("override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine)"))
        assertTrue(source.contains("externalLinkChannel?.setMethodCallHandler(null)"))
        assertTrue(source.contains("diagnosticsChannel?.setMethodCallHandler(null)"))
        assertFalse(source.contains("GeneratedPluginRegistrant"))
        assertFalse(source.contains("RideAlertBridge.install"))
        assertFalse(source.contains("IntegrityBridge.install"))
        assertFalse(source.contains("flutterEngine.destroy()"))
        assertFalse(source.contains("super.configureFlutterEngine(flutterEngine)"))
    }
}
