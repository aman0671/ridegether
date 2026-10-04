package app.ridegether.ridegether_v2

import android.content.Context
import app.ridegether.ridegether_v2.alerts.RideAlertBridge
import app.ridegether.ridegether_v2.auto.CarRuntimeBridge
import app.ridegether.ridegether_v2.integrity.IntegrityBridge
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugins.GeneratedPluginRegistrant

internal class SingleApplicationRuntime<T>(
    private val factory: () -> T,
    private val registerGeneratedPlugins: (T) -> Unit,
    private val registerApplicationBridges: (T) -> Unit,
    private val executeEntrypoint: (T) -> Unit,
    private val cache: (T) -> Unit,
) {
    @Volatile private var runtime: T? = null
    @Volatile private var startupFailure: Throwable? = null

    @Synchronized
    fun getOrCreate(): T {
        runtime?.let { return it }
        startupFailure?.let { throw IllegalStateException("Flutter runtime startup previously failed", it) }

        return try {
            factory().also { created ->
                registerGeneratedPlugins(created)
                registerApplicationBridges(created)
                executeEntrypoint(created)
                cache(created)
                runtime = created
            }
        } catch (error: Throwable) {
            startupFailure = error
            throw error
        }
    }
}

class RideGetherFlutterEngineOwner(context: Context) {
    private val applicationContext = context.applicationContext
    private val runtime =
        SingleApplicationRuntime(
            factory = {
                FlutterEngine(
                    applicationContext,
                    null,
                    false,
                )
            },
            registerGeneratedPlugins = { engine -> GeneratedPluginRegistrant.registerWith(engine) },
            registerApplicationBridges = { engine ->
                val messenger = engine.dartExecutor.binaryMessenger
                RideAlertBridge.install(applicationContext, messenger)
                IntegrityBridge.install(applicationContext, messenger)
                CarRuntimeBridge.install(messenger)
            },
            executeEntrypoint = { engine ->
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint.createDefault(),
                )
            },
            cache = { engine -> FlutterEngineCache.getInstance().put(CACHE_ID, engine) },
        )

    fun getOrCreate(): FlutterEngine = runtime.getOrCreate()

    companion object {
        internal const val CACHE_ID = "ridegether.application.engine"
    }
}
