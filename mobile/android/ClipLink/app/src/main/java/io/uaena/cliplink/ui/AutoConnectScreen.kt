package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.outlined.Key

/** What the Auto connect page shows. */
data class AutoConnectState(
    /** The switch as stored; it only reads On with a passcode to connect with. */
    val autoConnect: Boolean,
    val hasPassphrase: Boolean,
    /** A new passcode's key is still being derived; Change and Clear wait for it. */
    val passphraseBusy: Boolean,
)

data class AutoConnectActions(
    val onAutoConnectChange: (Boolean) -> Unit,
    val onSetPassphrase: (String) -> Unit,
    val onClearPassphrase: () -> Unit,
)

/**
 * Auto connect: its switch, then the passcode it connects with. Opened from
 * Me and from the pairing page.
 */
@Composable
fun AutoConnectScreen(
    state: AutoConnectState,
    actions: AutoConnectActions,
    contentPadding: PaddingValues,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var askingPasscode by rememberSaveable { mutableStateOf(false) }
    var confirmingClear by rememberSaveable { mutableStateOf(false) }

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(
                start = 16.dp,
                end = 16.dp,
                top = contentPadding.calculateTopPadding(),
                bottom = contentPadding.calculateBottomPadding() + 32.dp,
            ),
    ) {
        PageHeader("Auto connect", onBack)
        Spacer(Modifier.height(16.dp))
        SettingsGroup {
            ToggleRow(
                label = "Auto connect",
                checked = state.autoConnect && state.hasPassphrase,
                onCheckedChange = { on ->
                    // On needs a passcode to prove: ask for one first.
                    if (on && !state.hasPassphrase) askingPasscode = true else actions.onAutoConnectChange(on)
                },
            )
        }
        SectionHeader("Passcode")
        PasscodeGroup(
            hasPassphrase = state.hasPassphrase,
            busy = state.passphraseBusy,
            onSet = actions.onSetPassphrase,
            onClear = { confirmingClear = true },
        )
    }

    if (askingPasscode) {
        SetPasscodeDialog(
            busy = state.passphraseBusy,
            onSet = {
                askingPasscode = false
                actions.onSetPassphrase(it)
            },
            onDismiss = { askingPasscode = false },
        )
    }

    if (confirmingClear) {
        ConfirmDialog(
            title = "Clear passcode?",
            message = null,
            confirmLabel = "Clear",
            onConfirm = {
                confirmingClear = false
                actions.onClearPassphrase()
            },
            onDismiss = { confirmingClear = false },
        )
    }
}

/** Asked when Auto connect is turned on with no passcode yet; cancelled, it stays off. */
@Composable
private fun SetPasscodeDialog(busy: Boolean, onSet: (String) -> Unit, onDismiss: () -> Unit) {
    // Not saved, like PasscodeGroup's field: a passcode never goes into the saved state.
    var passphrase by remember { mutableStateOf("") }
    val set = { canSetPasscode(passphrase, busy).also { ok -> if (ok) onSet(passphrase) } }
    // fieldSubmit is taken inside each slot: the dialog is its own window, with
    // its own focus and keyboard.
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Set passcode") },
        text = { PasscodeField(passphrase, { passphrase = it }, onDone = fieldSubmit(set)) },
        confirmButton = {
            TextButton(onClick = fieldSubmit(set), enabled = canSetPasscode(passphrase, busy)) {
                IconLabel(Icons.Outlined.Key, "Set")
            }
        },
        dismissButton = { CancelTextButton(onDismiss) },
    )
}
