package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Check

/** A one-line text field inside a settings group, saved by the check at its end. */
@Composable
fun SavableField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    saveDescription: String,
    onSave: () -> Unit,
    placeholder: String? = null,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = true,
        trailingIcon = {
            IconButton(onClick = onSave) {
                Icon(Icons.Filled.Check, contentDescription = saveDescription)
            }
        },
        modifier = Modifier
            .fillMaxWidth()
            .padding(16.dp),
    )
}
