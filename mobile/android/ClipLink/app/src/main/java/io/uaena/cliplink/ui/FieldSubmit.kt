package io.uaena.cliplink.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController

/**
 * Wraps a text field's submit (keyboard Done / Go, or its own button). [submit]
 * returns whether it was taken: if so the field lets go of focus and the keyboard
 * goes away; if it was refused both stay, so the text can be corrected.
 */
@Composable
fun fieldSubmit(submit: () -> Boolean): () -> Unit {
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    return {
        if (submit()) {
            focusManager.clearFocus(force = true)
            keyboard?.hide()
        }
    }
}
