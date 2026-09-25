package app.ridegether.ridegether_v2.auto

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.Header
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template

data class RideGetherCarMessage(val eventId: String, val sender: String, val text: String)

/** Driver-safe recent ride history with a separate path to presets and voice reply. */
class RideGetherMessageScreen(
    carContext: CarContext,
    private val messages: List<RideGetherCarMessage>,
    private val onPresetSelected: (String) -> Unit,
    private val onCustomRequested: () -> Unit,
) : Screen(carContext) {
    override fun onGetTemplate(): Template {
        val items = ItemList.Builder()
        val recent = messages.takeLast(5)
        if (recent.isEmpty()) {
            items.addItem(Row.Builder().setTitle("No messages yet").build())
        } else {
            for (message in recent) {
                items.addItem(
                    Row.Builder()
                        .setTitle(message.sender)
                        .addText(message.text)
                        .build(),
                )
            }
        }
        items.addItem(
            Row.Builder()
                .setTitle("Send message")
                .setOnClickListener {
                    screenManager.push(
                        RideGetherMessageComposerScreen(
                            carContext,
                            onPresetSelected,
                            onCustomRequested,
                        ),
                    )
                }
                .build(),
        )
        return ListTemplate.Builder()
            .setHeader(
                Header.Builder()
                    .setStartHeaderAction(Action.BACK)
                    .setTitle("Ride messages")
                    .build(),
            )
            .setSingleList(items.build())
            .build()
    }
}

/** Presets plus Android Auto's native voice-reply path; no keyboard while driving. */
private class RideGetherMessageComposerScreen(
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
            .setHeader(
                Header.Builder()
                    .setStartHeaderAction(Action.BACK)
                    .setTitle("Message the group")
                    .build(),
            )
            .setSingleList(items.build())
            .build()
    }
}
