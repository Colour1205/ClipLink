package io.uaena.cliplink.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.DeviceRow
import io.uaena.cliplink.engine.DeviceSources
import io.uaena.cliplink.engine.displayNameOf
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Check

/** One chip: All, this device, or another device with its online dot. */
@Immutable
data class DeviceChoice(val id: String, val label: String, val peer: Boolean, val online: Boolean)

/** The chips for [sources] (see [DeviceSources.sources]), labelled the way the rest of the app names devices. */
fun deviceChoices(sources: List<String>, ownId: String, ownName: String, devices: List<DeviceRow>): List<DeviceChoice> {
    val byId = devices.associateBy { it.deviceId }
    return sources.map { id ->
        when (id) {
            DeviceSources.ALL -> DeviceChoice(id, "All", peer = false, online = false)
            ownId -> DeviceChoice(id, ownName.ifBlank { "This device" }, peer = false, online = false)
            else -> {
                val row = byId[id]
                DeviceChoice(id, displayNameOf(id, row?.name), peer = true, online = row?.online == true)
            }
        }
    }
}

/**
 * Synced's device filter: a sideways row of filter chips, All first. The
 * caller hides it when there is only one source (see [DeviceSources.offersChoice]).
 */
@Composable
fun DeviceFilterChips(
    choices: List<DeviceChoice>,
    selected: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyRow(
        modifier = modifier.fillMaxWidth(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(choices, key = { it.id }) { choice ->
            val isSelected = choice.id == selected
            FilterChip(
                selected = isSelected,
                onClick = { onSelect(choice.id) },
                label = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(choice.label, maxLines = 1)
                        if (choice.peer) {
                            Spacer(Modifier.width(8.dp))
                            OnlineDot(choice.online)
                        }
                    }
                },
                leadingIcon = if (isSelected) {
                    {
                        Icon(
                            Icons.Filled.Check,
                            contentDescription = null,
                            modifier = Modifier.size(FilterChipDefaults.IconSize),
                        )
                    }
                } else {
                    null
                },
            )
        }
    }
}

/** A device's presence: green while it is on the network, grey while it is not. */
@Composable
fun OnlineDot(online: Boolean, modifier: Modifier = Modifier) {
    val colour = if (online) OnlineGreen else MaterialTheme.colorScheme.outline
    Spacer(
        modifier
            .size(6.dp)
            .background(colour, CircleShape),
    )
}

/** The online dot's green, the same in both themes. */
internal val OnlineGreen = Color(0xFF34C759)
