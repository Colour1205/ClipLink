package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.outlined.Link

/**
 * The pairing page's Enter address: a field and Connect. It stays open while
 * the dial is under way ([connecting]) and closes once it has an answer, which
 * the page shows the way it shows every pairing answer.
 */
@Composable
fun AddressDialog(
    connecting: Boolean,
    onConnect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    // Saved: a rotation keeps what was typed.
    var typed by rememberSaveable { mutableStateOf("") }
    var dialled by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(connecting, dialled) {
        if (dialled && !connecting) onDismiss()
    }
    val canConnect = typed.isNotBlank() && !connecting
    val connect = {
        canConnect.also { ok ->
            if (ok) {
                dialled = true
                onConnect(typed)
            }
        }
    }
    // fieldSubmit is taken inside each slot: the dialog is its own window, with
    // its own focus and keyboard, so the page's would not let go of this field.
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Enter address") },
        text = {
            val submit = fieldSubmit(connect)
            OutlinedTextField(
                value = typed,
                onValueChange = { typed = it },
                placeholder = { Text("Address or pairing info") },
                singleLine = true,
                enabled = !connecting,
                keyboardOptions = KeyboardOptions(
                    keyboardType = KeyboardType.Uri,
                    autoCorrectEnabled = false,
                    imeAction = ImeAction.Go,
                ),
                keyboardActions = KeyboardActions(onGo = { submit() }),
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = {
            TextButton(
                onClick = fieldSubmit(connect),
                enabled = canConnect,
            ) {
                IconLabel(Icons.Outlined.Link, if (connecting) "Connecting…" else "Connect")
            }
        },
        dismissButton = { CancelTextButton(onDismiss) },
    )
}
