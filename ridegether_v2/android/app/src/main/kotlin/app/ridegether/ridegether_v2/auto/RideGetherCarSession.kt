package app.ridegether.ridegether_v2.auto

import android.content.Intent
import androidx.car.app.Screen
import androidx.car.app.Session

/** One session per host connection; hands the host the single shared navigation screen. */
class RideGetherCarSession : Session() {
    override fun onCreateScreen(intent: Intent): Screen = RideGetherNavigationScreen(carContext)
}
