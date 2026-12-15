package io.uaena.cliplink.ui.onboarding

import android.os.Build
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.uaena.cliplink.ui.TAP_HAPTIC
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Check

private class RowLook(val icon: ImageVector, val title: String, val sub: String)

/** Each row's icon and words; the clipboard one is the Me switch's own label, since it is that switch. */
private fun lookOf(row: PermissionRow): RowLook = when (row) {
    PermissionRow.Clipboard -> RowLook(OnbIcons.Send, "Send clipboard on open", "Clipboard")
    PermissionRow.Notifications -> RowLook(OnbIcons.Bell, "Pairing requests", "Notifications")
    PermissionRow.LocalNetwork -> RowLook(OnbIcons.Network, "Devices on this network", "Nearby devices")
}

/**
 * Step 3: what ClipLink can ask for, each with its own Allow, and Start into
 * the app. All can be left off; Send clipboard on open is also in Me, the
 * others in the system settings.
 */
@Composable
internal fun PermissionsStep(clipboard: PermissionAsk, onStart: () -> Unit) {
    val shown = rememberShown()
    val asks = mapOf(
        PermissionRow.Clipboard to clipboard,
        PermissionRow.Notifications to rememberNotificationsAsk(),
    ) + if (Build.VERSION.SDK_INT >= 37) mapOf(PermissionRow.LocalNetwork to rememberLocalNetworkAsk()) else emptyMap()
    val rows = OnboardingFlow.permissionRows(Build.VERSION.SDK_INT)

    Column(Modifier.fillMaxWidth()) {
        OnbTitle("Permissions", Modifier.fadeUp(shown, 0))
        OnbCard(Modifier.padding(top = 18.dp).fadeUp(shown, 1)) {
            rows.forEachIndexed { index, row ->
                if (index > 0) OnbDivider()
                val look = lookOf(row)
                val ask = asks.getValue(row)
                OnbRow {
                    OnbRowLead(look.icon, look.title, look.sub)
                    AllowPill(ask)
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 18.dp).fadeUp(shown, 2)) {
            OnbFillButton("Start", Icons.Filled.Check, onStart)
        }
    }
}

/** Allow, turning into a plain "Allowed" that pops in once it is. */
@Composable
private fun AllowPill(ask: PermissionAsk) {
    val haptics = LocalHapticFeedback.current
    AnimatedContent(
        targetState = ask.allowed,
        transitionSpec = {
            (scaleIn(spring(dampingRatio = 0.72f, stiffness = 400f), initialScale = 0.85f) + fadeIn()) togetherWith fadeOut()
        },
        contentAlignment = Alignment.CenterEnd,
        label = "allowPill",
    ) { allowed ->
        Box(Modifier.defaultMinSize(minWidth = 64.dp), contentAlignment = Alignment.CenterEnd) {
            if (allowed) {
                Text(
                    "Allowed",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            } else {
                FilledTonalButton(
                    onClick = {
                        haptics.performHapticFeedback(TAP_HAPTIC)
                        ask.ask()
                    },
                    contentPadding = PaddingValues(horizontal = 14.dp),
                    modifier = Modifier.heightIn(min = 36.dp),
                ) {
                    Text("Allow", fontSize = 14.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}
