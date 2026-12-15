package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.ShortNavigationBar
import androidx.compose.material3.ShortNavigationBarItem
import androidx.compose.material3.Text
import androidx.compose.material3.WideNavigationRail
import androidx.compose.material3.WideNavigationRailItem
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight

/**
 * The window's safe area: the system bars and the camera cutout. On a phone
 * on its side the cutout and the 3-button bar sit at the left or right edge,
 * where nothing kept clear of them before.
 */
val SafeAreaInsets: WindowInsets
    @Composable get() = WindowInsets.systemBars.union(WindowInsets.displayCutout)

/** The tabs at the foot of an upright phone. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TabBar(selected: Tab, onSelect: (Tab) -> Unit, modifier: Modifier = Modifier) {
    ShortNavigationBar(modifier) {
        Tab.entries.forEach { entry ->
            ShortNavigationBarItem(
                selected = selected == entry,
                onClick = { onSelect(entry) },
                icon = { TabIcon(entry, selected == entry) },
                label = { TabLabel(entry, selected == entry) },
            )
        }
    }
}

/**
 * The same tabs at the start edge of a wide window (Material's navigation
 * rail for medium and wider widths), centred top to bottom: on a phone on its
 * side that is where the thumb rests.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TabRail(selected: Tab, onSelect: (Tab) -> Unit, modifier: Modifier = Modifier) {
    // No FAB in the rail's header: on a phone on its side the three tabs and
    // a header's room do not fit in its height.
    WideNavigationRail(
        modifier = modifier,
        windowInsets = SafeAreaInsets.only(WindowInsetsSides.Start + WindowInsetsSides.Vertical),
        arrangement = Arrangement.Center,
    ) {
        Tab.entries.forEach { entry ->
            WideNavigationRailItem(
                selected = selected == entry,
                onClick = { onSelect(entry) },
                icon = { TabIcon(entry, selected == entry) },
                label = { TabLabel(entry, selected == entry) },
                railExpanded = false,
            )
        }
    }
}

@Composable
private fun TabIcon(entry: Tab, selected: Boolean) {
    Icon(if (selected) entry.selectedIcon else entry.icon, contentDescription = entry.label)
}

@Composable
private fun TabLabel(entry: Tab, selected: Boolean) {
    Text(entry.label, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal)
}
