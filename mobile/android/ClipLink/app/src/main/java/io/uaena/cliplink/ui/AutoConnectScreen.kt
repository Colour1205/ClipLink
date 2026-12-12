package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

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
 * Auto connect: its switch, then - only while it reads on - the passcode it connects with. Opened from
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
    // Saved, unlike the passcode itself: only that the field is waiting for one.
    var asking by rememberSaveable { mutableStateOf(false) }
    var confirmingClear by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.autoConnect, state.hasPassphrase) {
        asking = AutoConnectSwitch.stillAsking(asking, state.autoConnect, state.hasPassphrase)
    }
    val shownOn = AutoConnectSwitch.shownOn(state.autoConnect, state.hasPassphrase, asking)

    Column(
        modifier
            .fillMaxSize()
            // A phone-like column in the middle of a wide window: a form stretched across it is hard to read.
            .wrapContentWidth()
            .widthIn(max = SUB_PAGE_MAX_DP.dp)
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
                checked = shownOn,
                onCheckedChange = { on ->
                    when (AutoConnectSwitch.toggle(on, state.hasPassphrase)) {
                        // The passcode field below is the one place it is asked for.
                        AutoConnectToggle.AskPasscode -> asking = true
                        AutoConnectToggle.Enable -> actions.onAutoConnectChange(true)
                        AutoConnectToggle.Disable -> {
                            asking = false
                            actions.onAutoConnectChange(false)
                        }
                    }
                },
                // Held while a passcode's key derives, as HarmonyOS does: a first Set turns Auto
                // connect on when it lands, so an Off flipped meanwhile would be undone.
                enabled = !state.passphraseBusy,
            )
        }
        if (AutoConnectSwitch.showsPasscode(shownOn)) {
            SectionHeader("Passcode")
            PasscodeGroup(
                hasPassphrase = state.hasPassphrase,
                busy = state.passphraseBusy,
                onSet = actions.onSetPassphrase,
                onClear = { confirmingClear = true },
            )
        }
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
