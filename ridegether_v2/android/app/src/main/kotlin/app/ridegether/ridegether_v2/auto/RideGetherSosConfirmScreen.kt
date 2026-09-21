package app.ridegether.ridegether_v2.auto

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.Header
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Template

/**
 * Two-step SOS confirmation so a stray action-strip tap can't send SOS by accident. Confirming
 * only asks the phone to create the SOS event (see [RideAlertBridge]); it never talks to the
 * backend directly, matching the phone's own create-SOS flow exactly.
 */
class RideGetherSosConfirmScreen(carContext: CarContext, private val onConfirm: () -> Unit) :
    Screen(carContext) {
    override fun onGetTemplate(): Template =
        MessageTemplate.Builder("Send SOS to your ride group?")
            .setHeader(Header.Builder().setTitle("SOS").build())
            .addAction(
                Action.Builder()
                    .setTitle("Send SOS")
                    .setOnClickListener {
                        onConfirm()
                        screenManager.pop()
                    }
                    .build(),
            )
            .addAction(
                Action.Builder().setTitle("Cancel").setOnClickListener { screenManager.pop() }.build(),
            )
            .build()
}
