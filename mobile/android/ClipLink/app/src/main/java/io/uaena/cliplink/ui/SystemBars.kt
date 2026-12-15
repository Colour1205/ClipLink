package io.uaena.cliplink.ui

import android.graphics.Color
import android.view.Window

/**
 * Lets the page itself show through the system navigation bar.
 *
 * enableEdgeToEdge() leaves the bar transparent but switches the system's
 * contrast protection on, and with it the system lays its own translucent
 * scrim over the bar (on some phones even with gesture navigation): a pale
 * strip under the tab bar and under every page. Each screen already keeps its
 * controls clear of the bar with insets, so the scrim protects nothing.
 *
 * A dialog that draws over the whole screen is a window of its own, with its
 * own bar, so it needs the same.
 */
@Suppress("DEPRECATION") // navigationBarColor: ignored from API 35, which draws the bar transparent anyway.
fun Window.showPageUnderNavigationBar() {
    navigationBarColor = Color.TRANSPARENT
    isNavigationBarContrastEnforced = false
}
