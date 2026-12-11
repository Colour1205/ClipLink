package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.fluent.Folder
import io.uaena.cliplink.ui.icons.outlined.ContentPaste

/**
 * Paste and the file picker at the foot of Synced, in one snug pill as on
 * HarmonyOS: 6dp round the buttons and between them. The floating toolbar it
 * replaces padded a 40dp button into a 64dp blob. The folder is a tinted
 * circle as tall as Paste, like HarmonyOS's.
 */
@Composable
fun PasteDock(onPaste: () -> Unit, onPickFile: () -> Unit, modifier: Modifier = Modifier) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainer,
        shadowElevation = 3.dp,
        modifier = modifier,
    ) {
        // The 48dp minimum touch size added 4dp above and below the 40dp
        // buttons, so the pill was roomier top and bottom than at the sides.
        // Off here: the pill's own 6dp border keeps each button easy to hit.
        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(DOCK_GAP),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(DOCK_GAP),
            ) {
                Button(onClick = onPaste, contentPadding = ButtonDefaults.ButtonWithIconContentPadding) {
                    Icon(Icons.Outlined.ContentPaste, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
                    Spacer(Modifier.width(ButtonDefaults.IconSpacing))
                    Text("Paste")
                }
                FilledTonalIconButton(onClick = onPickFile, modifier = Modifier.size(ButtonDefaults.MinHeight)) {
                    Icon(Icons.Fluent.Folder, contentDescription = "Send a file", modifier = Modifier.size(20.dp))
                }
            }
        }
    }
}

private val DOCK_GAP = 6.dp
