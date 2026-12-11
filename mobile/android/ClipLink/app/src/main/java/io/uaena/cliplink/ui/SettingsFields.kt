package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Check

/**
 * A one-line text field inside a settings group, saved by the check at its end
 * or by the keyboard's Done. [onSave] returns whether the text was taken; taken,
 * the field lets go of focus and the keyboard goes away.
 */
@Composable
fun SavableField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    saveDescription: String,
    onSave: () -> Boolean,
    placeholder: String? = null,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
) {
    val save = fieldSubmit(onSave)
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = true,
        trailingIcon = {
            IconButton(onClick = save) {
                Icon(Icons.Filled.Check, contentDescription = saveDescription)
            }
        },
        keyboardOptions = keyboardOptions.copy(imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { save() }),
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
    )
}
