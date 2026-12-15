package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.Discoverability
import io.uaena.cliplink.engine.fingerprintOf
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.ChevronRight
import io.uaena.cliplink.ui.icons.outlined.DeleteOutline

data class MeState(
    val ownDeviceId: String,
    /** What the user typed as this device's name; empty means [defaultDeviceName]. */
    val deviceNameOverride: String,
    val defaultDeviceName: String,
    /** Auto connect is on and has a passcode to connect with. */
    val autoConnectOn: Boolean,
    val discoverability: Discoverability,
    val tailscaleIp: String,
    val keepAlive: Boolean,
    val autoApply: Boolean,
    val autoCapture: Boolean,
    val dynamicColor: Boolean,
    val localAddresses: List<String>,
)

data class MeActions(
    val onSaveTailscaleIp: (String) -> Boolean,
    val onSaveDeviceName: (String) -> Unit,
    val onKeepAliveChange: (Boolean) -> Unit,
    val onAutoApplyChange: (Boolean) -> Unit,
    val onAutoCaptureChange: (Boolean) -> Unit,
    val onDynamicColorChange: (Boolean) -> Unit,
    val onClearHistory: () -> Unit,
)

/** An address, not words: never corrected, learned or suggested. */
private val TailscaleKeyboard = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false)

@Composable
fun MeScreen(
    state: MeState,
    actions: MeActions,
    onDiscoverabilityChange: (Discoverability) -> Unit,
    contentPadding: PaddingValues,
    onOpenAutoConnect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var tailscale by rememberSaveable(state.tailscaleIp) { mutableStateOf(state.tailscaleIp) }
    var deviceName by rememberSaveable(state.deviceNameOverride) { mutableStateOf(state.deviceNameOverride) }
    var confirmingClear by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val version = remember { appVersionDetail(context) }

    // Settings keep a readable width on a wide window, centred.
    BoxWithConstraints(modifier.fillMaxSize()) {
        val side = readableSidePaddingDp(maxWidth.value).dp
        LazyColumn(
            contentPadding = PaddingValues(
                start = side,
                end = side,
                bottom = contentPadding.calculateBottomPadding() + 32.dp,
            ),
            modifier = Modifier.fillMaxSize(),
        ) {
            item { ScreenTitle("Me", contentPadding.calculateTopPadding()) }
            item { DeviceHero(state) }

            item { SectionHeader("Device") }
            item {
                SettingsGroup {
                    SavableField(
                        value = deviceName,
                        onValueChange = { deviceName = it },
                        label = "Device name",
                        saveDescription = "Save device name",
                        onSave = {
                            actions.onSaveDeviceName(deviceName)
                            true
                        },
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

            item { SectionHeader("Network") }
            item {
                SettingsGroup {
                    DiscoverabilityRow(state.discoverability, onDiscoverabilityChange)
                    SettingsDivider()
                    LinkRow(
                        label = "Auto connect",
                        trailingIcon = Icons.Filled.ChevronRight,
                        onClick = onOpenAutoConnect,
                        value = if (state.autoConnectOn) "On" else "Off",
                    )
                    SettingsDivider()
                    SavableField(
                        value = tailscale,
                        onValueChange = { tailscale = it },
                        label = "Tailscale IP",
                        saveDescription = "Save Tailscale IP",
                        onSave = { actions.onSaveTailscaleIp(tailscale) },
                        keyboardOptions = TailscaleKeyboard,
                    )
                }
            }

            item { SectionHeader("Appearance") }
            item {
                SettingsGroup {
                    ToggleRow("Wallpaper colours", state.dynamicColor, actions.onDynamicColorChange)
                }
            }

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
}

/** This device: its name, the fingerprint pairing prompts elsewhere show, and its addresses. */
@Composable
private fun DeviceHero(state: MeState) {
    val shownName = state.deviceNameOverride.ifBlank { state.defaultDeviceName }
    val onContainer = MaterialTheme.colorScheme.onPrimaryContainer
    Surface(
        shape = RoundedCornerShape(28.dp),
        color = MaterialTheme.colorScheme.primaryContainer,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(20.dp)) {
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
                Text(
                    "Fingerprint: ${fingerprintOf(state.ownDeviceId)}",
                    style = MaterialTheme.typography.bodyMedium,
                    fontFamily = FontFamily.Monospace,
                    color = onContainer,
                )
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
