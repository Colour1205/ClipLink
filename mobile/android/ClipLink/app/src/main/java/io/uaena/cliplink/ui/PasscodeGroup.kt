package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.outlined.DeleteOutline
import io.uaena.cliplink.ui.icons.outlined.Key
import io.uaena.cliplink.ui.icons.outlined.Visibility
import io.uaena.cliplink.ui.icons.outlined.VisibilityOff

/** The passcode fields' keyboard: for a password, never corrected, learned or suggested. */
private val PasscodeKeyboard = KeyboardOptions(
    keyboardType = KeyboardType.Password,
    autoCorrectEnabled = false,
    imeAction = ImeAction.Done,
)

/**
 * The passcode's field: hidden until its eye shows it. One field, not two: a
 * passcode typed blind and never confirmed can be mistyped into one nobody can
 * reproduce on the other device, so the eye lets it be read back before it is set.
 */
@Composable
fun PasscodeField(
    value: String,
    onValueChange: (String) -> Unit,
    onDone: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var shown by remember { mutableStateOf(false) }
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text("Passcode") },
        singleLine = true,
        visualTransformation = if (shown) VisualTransformation.None else PasswordVisualTransformation(),
        trailingIcon = {
            IconButton(onClick = { shown = !shown }) {
                Icon(
                    if (shown) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                    contentDescription = if (shown) "Hide passcode" else "Show passcode",
                )
            }
        },
        keyboardOptions = PasscodeKeyboard,
        // Done still puts the keyboard away, as it did before it also set the passcode.
        keyboardActions = KeyboardActions(onDone = {
            onDone()
            defaultKeyboardAction(ImeAction.Done)
        }),
        modifier = modifier.fillMaxWidth(),
    )
}

/**
 * The shared passcode's field and its Set / Clear buttons, inside a settings group.
 * [busy]: a new passcode's key is still being derived; both buttons wait for it,
 * so a Change and a Clear can never cross.
 */
@Composable
fun PasscodeGroup(
    hasPassphrase: Boolean,
    busy: Boolean,
    onSet: (String) -> Unit,
    onClear: () -> Unit,
) {
    // Deliberately NOT saved: a passcode must not end up in the saved-state
    // Bundle (which can be written to disk when the process is killed), so a
    // recreation clears this field and hides it again.
    var passphrase by remember { mutableStateOf("") }
    val set = {
        if (canSetPasscode(passphrase, busy)) {
            onSet(passphrase)
            passphrase = ""
        }
    }

    SettingsGroup {
        Column(Modifier.padding(16.dp)) {
            PasscodeField(passphrase, { passphrase = it }, onDone = set)
            // Wraps: both labels side by side don't fit a narrow phone.
            FlowRow(
                Modifier.padding(top = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                // No minimum length - blank is the only thing refused, and the
                // engine trims before deriving the key.
                Button(
                    onClick = set,
                    enabled = canSetPasscode(passphrase, busy),
                ) {
                    IconLabel(Icons.Outlined.Key, if (hasPassphrase) "Change passcode" else "Set passcode")
                }
                if (hasPassphrase) {
                    TextButton(
                        onClick = onClear,
                        enabled = !busy,
                        colors = ButtonDefaults.textButtonColors(
                            contentColor = MaterialTheme.colorScheme.error,
                        ),
                    ) {
                        IconLabel(Icons.Outlined.DeleteOutline, "Clear passcode")
                    }
                }
            }
        }
    }
}
