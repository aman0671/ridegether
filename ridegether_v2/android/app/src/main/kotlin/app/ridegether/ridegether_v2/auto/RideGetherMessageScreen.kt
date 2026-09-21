package app.ridegether.ridegether_v2.auto

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Header
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template

/**
 * Driver-safe message list: existing RideGether presets plus a Custom row that hands off to
 * Android Auto's own voice-reply prompt (see [RideGetherVoiceReplyPrompt]). No keyboard entry is
 * offered here while driving.
 */
class RideGetherMessageScreen(
    carContext: CarContext,
    private val onPresetSelected: (String) -> Unit,
    private val onCustomRequested: () -> Unit,
) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val items = ItemList.Builder()
        for (preset in RideGetherMessagePresets.all) {
            items.addItem(
                Row.Builder()
                    .setTitle(preset.label)
                    .setOnClickListener {
                        onPresetSelected(preset.code)
                        screenManager.pop()
                    }
                    .build(),
            )
        }
        items.addItem(
            Row.Builder()
                .setTitle("Custom")
                .setOnClickListener {
                    onCustomRequested()
                    screenManager.pop()
                }
                .build(),
        )
        return ListTemplate.Builder()
            .setHeader(Header.Builder().setTitle("Message the group").build())
            .setSingleList(items.build())
            .build()
    }
}
