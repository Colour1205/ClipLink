package io.uaena.cliplink.ui.onboarding

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.uaena.cliplink.ui.TAP_HAPTIC
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.automirrored.outlined.OpenInNew
import io.uaena.cliplink.ui.icons.filled.Check
import io.uaena.cliplink.ui.icons.filled.Close

/** The privacy policy, in the browser. The same page the HarmonyOS sheet opens. */
const val PRIVACY_URL = "https://cliplink.uaena.io/privacy.html"

private class ConsentPoint(val icon: ImageVector, val text: String)

private val Points = listOf(
    ConsentPoint(OnbIcons.Lock, "Items go straight between your devices, encrypted, never through a server"),
    ConsentPoint(OnbIcons.NoAccount, "No account, no ads, no data collection"),
    ConsentPoint(OnbIcons.Clipboard, "Your clipboard is read only after you allow it"),
)

/**
 * Step 2: what ClipLink does with your data, the policy, and Agree or
 * Disagree. Nothing is read, asked for or sent before Agree.
 */
@Composable
internal fun ConsentStep(onPolicy: () -> Unit, onAgree: () -> Unit, onDisagree: () -> Unit) {
    val shown = rememberShown()
    val haptics = LocalHapticFeedback.current
    Column(Modifier.fillMaxWidth()) {
        OnbTitle("Privacy", Modifier.fadeUp(shown, 0))
        OnbCard(Modifier.padding(top = 18.dp).fadeUp(shown, 1)) {
            Points.forEach { point ->
                OnbRow { OnbRowLead(point.icon, point.text) }
                OnbDivider()
            }
            OnbRow(
                Modifier.clickable(role = Role.Button) {
                    haptics.performHapticFeedback(TAP_HAPTIC)
                    onPolicy()
                },
            ) {
                OnbRowLead(OnbIcons.Doc, "Privacy policy")
                Icon(
                    Icons.AutoMirrored.Outlined.OpenInNew,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
        Text(
            "By tapping Agree you accept the Privacy policy",
            fontSize = 12.sp,
            lineHeight = 17.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(top = 12.dp).fadeUp(shown, 2),
        )
        Row(
            Modifier.fillMaxWidth().padding(top = 18.dp).fadeUp(shown, 3),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            OnbTonalButton("Disagree", Icons.Filled.Close, onDisagree)
            OnbFillButton("Agree", Icons.Filled.Check, onAgree)
        }
    }
}
