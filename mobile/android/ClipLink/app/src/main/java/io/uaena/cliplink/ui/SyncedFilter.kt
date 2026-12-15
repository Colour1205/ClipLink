package io.uaena.cliplink.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import io.uaena.cliplink.engine.DeviceRow
import io.uaena.cliplink.engine.DeviceSources

/** Synced under its device filter: the items shown, the chips offered (none with one source) and the chip in effect. */
@Immutable
data class SyncedFilter(val items: List<KeyedItem>, val choices: List<DeviceChoice>, val active: String)

/**
 * Applies the saved chip [selected] to [items]. A chip whose device is no
 * longer a source falls back to All, without changing what was saved.
 */
@Composable
fun rememberSyncedFilter(
    items: List<KeyedItem>,
    selected: String,
    ownId: String,
    ownName: String,
    devices: List<DeviceRow>,
): SyncedFilter {
    val sources = remember(items, ownId, devices) {
        DeviceSources.sources(
            items.map { it.item.entry.deviceId },
            ownId,
            devices.map { DeviceSources.Known(it.deviceId, it.name, it.trusted) },
        )
    }
    val active = DeviceSources.resolve(selected, sources)
    val shown = remember(items, active) { DeviceSources.filter(items, active) { it.item.entry.deviceId } }
    val choices = remember(sources, ownId, ownName, devices) {
        if (DeviceSources.offersChoice(sources)) deviceChoices(sources, ownId, ownName, devices) else emptyList()
    }
    return SyncedFilter(shown, choices, active)
}
