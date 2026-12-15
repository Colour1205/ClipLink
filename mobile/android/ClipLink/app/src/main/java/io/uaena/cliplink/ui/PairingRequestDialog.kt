package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import io.uaena.cliplink.engine.PairingRequest
import io.uaena.cliplink.engine.fingerprintOf
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Check
import io.uaena.cliplink.ui.icons.filled.Close

/** Shown with every pairing request, in the dialog and in its notification. */
const val PAIRING_TRUST_WARNING = "Only trust it if you're pairing it now."

/** A pairing request's title, in the dialog and in its notification. */
fun pairingTitle(request: PairingRequest): String = "Pair with ${request.name ?: "a device with no name"}?"

/**
 * The id's fingerprint, the same one the Me screen shows for its own id (here
 * and on iOS), so the two can be compared: a name is self-claimed, an id is not.
 */
fun pairingFingerprintLine(request: PairingRequest): String = "Fingerprint: ${fingerprintOf(request.deviceId)}"

/**
 * A pairing request, asked as a modal dialog over whatever screen is open -
 * not a page of its own. (When the app is not in front the same two answers
 * come from a notification; see service/PairingNotifier.kt.)
 *
 * Trust or Ignore, and only those: Ignore closes this one request and
 * remembers nothing, so the device can ask again. Blocking is a deliberate
 * act on the Devices tab, not something to do by accident from a prompt.
 *
 * The name is whatever the peer claims, so the id's fingerprint sits right
 * under it - two devices can share a name, never an id.
 */
@Composable
fun PairingRequestDialog(
    request: PairingRequest,
    onTrust: () -> Unit,
    onIgnore: () -> Unit,
) {
    AlertDialog(
        // Back counts as Ignore; a tap outside does not, since that would
        // quietly turn away a request somebody was reading.
        onDismissRequest = onIgnore,
        properties = DialogProperties(dismissOnClickOutside = false),
        title = { Text(pairingTitle(request)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(PAIRING_TRUST_WARNING)
                Text(
                    pairingFingerprintLine(request),
                    style = MaterialTheme.typography.labelMedium,
                    fontFamily = FontFamily.Monospace,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = { TextButton(onClick = onTrust) { IconLabel(Icons.Filled.Check, "Trust") } },
        dismissButton = { TextButton(onClick = onIgnore) { IconLabel(Icons.Filled.Close, "Ignore") } },
    )
}
