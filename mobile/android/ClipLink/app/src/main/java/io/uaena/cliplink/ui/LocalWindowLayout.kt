package io.uaena.cliplink.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo

/**
 * The window's layout, for any screen that changes with it (a header that
 * shrinks on a short window). Portrait by default, so a screen shown outside
 * the shell (a preview) looks as on an upright phone.
 */
val LocalWindowLayout = compositionLocalOf { WindowLayout.Portrait }

/**
 * The layout for the window as it is now. Read from the window, not from the
 * Activity's configuration: the Activity handles rotation itself (no
 * recreation), and a split-screen window is narrower than the display.
 */
@Composable
fun rememberWindowLayout(): WindowLayout {
    val size = LocalWindowInfo.current.containerSize
    val density = LocalDensity.current
    return remember(size, density) {
        with(density) { WindowLayout.of(size.width.toDp().value, size.height.toDp().value) }
    }
}
