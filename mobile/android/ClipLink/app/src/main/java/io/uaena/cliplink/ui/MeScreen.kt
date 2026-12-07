package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.LogLine
import io.uaena.cliplink.engine.fingerprintOf
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.outlined.ContentCopy
import io.uaena.cliplink.ui.icons.outlined.DeleteOutline

data class MeState(
    val ownDeviceId: String,
    /** What the user typed as this device's name; empty means [defaultDeviceName]. */
    val deviceNameOverride: String,
    val defaultDeviceName: String,
    val hasPassphrase: Boolean,
    /** A new passcode's key is still being derived; Change and Clear wait for it. */
    val passphraseBusy: Boolean,
    val tailscaleIp: String,
    val keepAlive: Boolean,
    val autoApply: Boolean,
    val autoCapture: Boolean,
    val dynamicColor: Boolean,
    val localAddresses: List<String>,
    val log: List<LogLine>,
)

data class MeActions(
    val onSetPassphrase: (String) -> Unit,
    val onClearPassphrase: () -> Unit,
    val onSaveTailscaleIp: (String) -> Unit,
    val onSaveDeviceName: (String) -> Unit,
    val onKeepAliveChange: (Boolean) -> Unit,
    val onAutoApplyChange: (Boolean) -> Unit,
    val onAutoCaptureChange: (Boolean) -> Unit,
    val onDynamicColorChange: (Boolean) -> Unit,
    val onClearHistory: () -> Unit,
    val onCopyDeviceId: () -> Unit,
)

@Composable
fun MeScreen(
    state: MeState,
    actions: MeActions,
    contentPadding: PaddingValues,
    modifier: Modifier = Modifier,
) {
    var tailscale by rememberSaveable(state.tailscaleIp) { mutableStateOf(state.tailscaleIp) }
    var deviceName by rememberSaveable(state.deviceNameOverride) { mutableStateOf(state.deviceNameOverride) }
    var confirmingClear by rememberSaveable { mutableStateOf(false) }
    var confirmingClearPassphrase by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val version = remember { appVersionDetail(context) }

    LazyColumn(
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            bottom = contentPadding.calculateBottomPadding() + 32.dp,
        ),
        modifier = modifier.fillMaxSize(),
    ) {
        item { ScreenTitle("Me", contentPadding.calculateTopPadding()) }
        item { DeviceHero(state, actions.onCopyDeviceId) }

        item { SectionHeader("Device") }
        item {
            SettingsGroup {
                SavableField(
                    value = deviceName,
                    onValueChange = { deviceName = it },
                    label = "Device name",
                    saveDescription = "Save device name",
                    onSave = { actions.onSaveDeviceName(deviceName) },
                    // Empty field = the phone's own name, so show which one that is.
                    placeholder = state.defaultDeviceName,
                )
            }
        }

        item { SectionHeader("Sync") }
        item {
            SettingsGroup {
                ToggleRow("Send clipboard on open", state.autoCapture, actions.onAutoCaptureChange)
                SettingsDivider()
                ToggleRow("Sync in background", state.keepAlive, actions.onKeepAliveChange)
                SettingsDivider()
                ToggleRow("Copy received items", state.autoApply, actions.onAutoApplyChange)
            }
        }

        item { SectionHeader("Pairing") }
        item {
            PasscodeGroup(
                hasPassphrase = state.hasPassphrase,
                busy = state.passphraseBusy,
                onSet = actions.onSetPassphrase,
                onClear = { confirmingClearPassphrase = true },
            )
        }

        item { SectionHeader("Network") }
        item {
            SettingsGroup {
                SavableField(
                    value = tailscale,
                    onValueChange = { tailscale = it },
                    label = "Tailscale IP",
                    saveDescription = "Save Tailscale IP",
                    onSave = { actions.onSaveTailscaleIp(tailscale) },
                )
            }
        }

        item { SectionHeader("Appearance") }
        item {
            SettingsGroup {
                ToggleRow("Wallpaper colours", state.dynamicColor, actions.onDynamicColorChange)
            }
        }

        // Data and About sit above the activity log: it runs to sixty lines,
        // and nobody would scroll past them to find these.
        item { SectionHeader("Data") }
        item {
            SettingsGroup {
                ActionRow(
                    label = "Clear synced history",
                    icon = Icons.Outlined.DeleteOutline,
                    onClick = { confirmingClear = true },
                    destructive = true,
                )
            }
        }

        if (version != null) {
            item { SectionHeader("About") }
            item { SettingsGroup { InfoRow("Version", version) } }
        }

        item { SectionHeader("Activity log") }
        if (state.log.isEmpty()) {
            item { SettingsGroup { InfoRow("No activity yet", "") } }
        } else {
            items(state.log, key = { it.id }) { line -> LogRow(line) }
        }
    }

    if (confirmingClear) {
        ConfirmDialog(
            title = "Clear synced history?",
            message = DeleteWording.CLEAR_BODY,
            confirmLabel = "Clear all",
            onConfirm = {
                confirmingClear = false
                actions.onClearHistory()
            },
            onDismiss = { confirmingClear = false },
        )
    }

    if (confirmingClearPassphrase) {
        ConfirmDialog(
            title = "Clear passcode?",
            message = null,
            confirmLabel = "Clear",
            onConfirm = {
                confirmingClearPassphrase = false
                actions.onClearPassphrase()
            },
            onDismiss = { confirmingClearPassphrase = false },
        )
    }
}

/** This device: its name, the fingerprint pairing prompts elsewhere show, and its addresses. */
@Composable
private fun DeviceHero(state: MeState, onCopyDeviceId: () -> Unit) {
    val shownName = state.deviceNameOverride.ifBlank { state.defaultDeviceName }
    val onContainer = MaterialTheme.colorScheme.onPrimaryContainer
    Surface(
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.primaryContainer,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(start = 20.dp, top = 20.dp, end = 8.dp, bottom = 20.dp)) {
            if (shownName.isNotEmpty()) {
                Text(
                    shownName,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = onContainer,
                )
            }
            // The id's first characters are the same for every device, so the
            // fingerprint is what a pairing prompt shows for comparing.
            if (state.ownDeviceId.isNotEmpty()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "Fingerprint: ${fingerprintOf(state.ownDeviceId)}",
                        style = MaterialTheme.typography.bodyMedium,
                        fontFamily = FontFamily.Monospace,
                        color = onContainer,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = onCopyDeviceId) {
                        Icon(Icons.Outlined.ContentCopy, contentDescription = "Copy device ID", tint = onContainer)
                    }
                }
            }
            if (state.localAddresses.isNotEmpty()) {
                Spacer(Modifier.height(4.dp))
                Text(
                    state.localAddresses.joinToString("  •  "),
                    style = MaterialTheme.typography.labelSmall,
                    color = onContainer,
                )
            }
        }
    }
}

@Composable
private fun LogRow(line: LogLine) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp),
    ) {
        Text(
            line.time,
            style = MaterialTheme.typography.labelSmall,
            fontFamily = FontFamily.Monospace,
            color = MaterialTheme.colorScheme.primary,
        )
        Spacer(Modifier.width(10.dp))
        Text(
            line.message,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
