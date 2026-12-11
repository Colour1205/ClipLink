package io.uaena.cliplink.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.Discoverability
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.ArrowDropDown
import io.uaena.cliplink.ui.icons.filled.Check
import io.uaena.cliplink.ui.icons.fluent.Eye
import io.uaena.cliplink.ui.icons.fluent.EyeOff
import io.uaena.cliplink.ui.icons.fluent.Link

private const val TITLE = "Discoverability"

val Discoverability.label: String
    get() = when (this) {
        Discoverability.On -> "On"
        Discoverability.WhenPairing -> "When pairing"
        Discoverability.Off -> "Off"
    }

/** Each option's own icon, for the menu. */
private val Discoverability.icon: ImageVector
    get() = when (this) {
        Discoverability.On -> Icons.Fluent.Eye
        Discoverability.WhenPairing -> Icons.Fluent.Link
        Discoverability.Off -> Icons.Fluent.EyeOff
    }

/** The setting's eye, as on Windows: crossed out only when nobody new can find this device. */
private val Discoverability.eye: ImageVector
    get() = if (this == Discoverability.Off) Icons.Fluent.EyeOff else Icons.Fluent.Eye

/** The Me screen's row: the setting's name, and the value in effect, which opens the choices. */
@Composable
fun DiscoverabilityRow(value: Discoverability, onChange: (Discoverability) -> Unit) {
    var open by remember { mutableStateOf(false) }
    RowFrame(Modifier.clickable(role = Role.DropdownList) { open = true }) {
        RowLabel(TITLE, Modifier.weight(1f))
        Box {
            Row(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val tint = MaterialTheme.colorScheme.onSurfaceVariant
                Icon(value.eye, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
                Text(value.label, style = MaterialTheme.typography.bodyMedium, color = tint, maxLines = 1)
                Icon(Icons.Filled.ArrowDropDown, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
            }
            DiscoverabilityMenu(open, value, onChange, onDismiss = { open = false })
        }
    }
}

/**
 * The pairing page's header control: the value in effect, there to see while
 * pairing - Off is why nobody finds this device - and to change on the spot.
 * As tall as the header's back button. Always one line: on a narrow phone the
 * text steps down to the smallest label size, then the value ends in an
 * ellipsis, as HarmonyOS's title-bar Select does.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun DiscoverabilityDropdown(value: Discoverability, onChange: (Discoverability) -> Unit, modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        TextButton(
            onClick = { open = true },
            modifier = Modifier.height(IconButtonDefaults.smallContainerSize().height),
            contentPadding = PaddingValues(start = 8.dp),
        ) {
            Text(
                "$TITLE: ${value.label}",
                modifier = Modifier.weight(1f, fill = false),
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Ellipsis,
                autoSize = TextAutoSize.StepBased(
                    minFontSize = MaterialTheme.typography.labelSmall.fontSize,
                    maxFontSize = LocalTextStyle.current.fontSize,
                ),
            )
            Icon(Icons.Filled.ArrowDropDown, contentDescription = null)
        }
        DiscoverabilityMenu(open, value, onChange, onDismiss = { open = false })
    }
}

/** The three choices, the current one ticked; picking one closes the menu. */
@Composable
private fun DiscoverabilityMenu(
    expanded: Boolean,
    value: Discoverability,
    onChange: (Discoverability) -> Unit,
    onDismiss: () -> Unit,
) {
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        Discoverability.entries.forEach { option ->
            DropdownMenuItem(
                text = { Text(option.label) },
                leadingIcon = { Icon(option.icon, contentDescription = null) },
                trailingIcon = if (option == value) {
                    { Icon(Icons.Filled.Check, contentDescription = null) }
                } else {
                    null
                },
                onClick = {
                    onDismiss()
                    if (option != value) onChange(option)
                },
            )
        }
    }
}
