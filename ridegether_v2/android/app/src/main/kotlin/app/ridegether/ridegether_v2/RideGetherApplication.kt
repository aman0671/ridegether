package app.ridegether.ridegether_v2

import android.content.Context
import android.content.pm.ApplicationInfo
import android.util.Log
import io.flutter.app.FlutterApplication

class RideGetherApplication : FlutterApplication() {
    lateinit var flutterEngineOwner: RideGetherFlutterEngineOwner
        private set

    override fun onCreate() {
        super.onCreate()
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            val previousHandler = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                try {
                    getSharedPreferences(DIAGNOSTICS_PREFERENCES, Context.MODE_PRIVATE)
                        .edit()
                        .putString(UNCAUGHT_EXCEPTION_KEY, Log.getStackTraceString(throwable))
                        .putLong(UNCAUGHT_EXCEPTION_TIME_KEY, System.currentTimeMillis())
                        .commit()
                } catch (_: Throwable) {
                    // Never interfere with Android's original crash handling.
                }
                previousHandler?.uncaughtException(thread, throwable)
            }
        }
        flutterEngineOwner = RideGetherFlutterEngineOwner(this)
    }

    companion object {
        private const val DIAGNOSTICS_PREFERENCES = "navigation_diagnostics"
        private const val UNCAUGHT_EXCEPTION_KEY = "last_uncaught_exception"
        private const val UNCAUGHT_EXCEPTION_TIME_KEY = "last_uncaught_exception_time"
    }
}
