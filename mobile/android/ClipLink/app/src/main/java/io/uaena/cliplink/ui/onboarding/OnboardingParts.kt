package io.uaena.cliplink.ui.onboarding

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.uaena.cliplink.ui.TAP_HAPTIC

// What the first-launch sheet's steps share: the card rows, the two button
// styles and the staggered fade-up each step plays as it comes in. The sizes
// follow the HarmonyOS sheet (ui/onboarding/OnboardingParts.ets).

internal val OnbEase = CubicBezierEasing(0.3f, 0.7f, 0.2f, 1f)
private val CardRadius = 22.dp
private val ButtonHeight = 52.dp

/** True from the first frame on: what a step's children animate towards as it comes in. */
@Composable
internal fun rememberShown(): Boolean {
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { shown = true }
    return shown
}

/** The fade-up of a step's children: child [index] starts a little after the one above it. */
@Composable
internal fun Modifier.fadeUp(shown: Boolean, index: Int): Modifier {
    val progress by animateFloatAsState(
        targetValue = if (shown) 1f else 0f,
        animationSpec = tween(durationMillis = 420, delayMillis = 90 + index * 45, easing = OnbEase),
        label = "fadeUp",
    )
    return graphicsLayer {
        alpha = progress
        translationY = (1f - progress) * 10.dp.toPx()
    }
}

@Composable
internal fun OnbTitle(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        fontSize = 26.sp,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = modifier.fillMaxWidth(),
    )
}

/** One rounded card of rows; put [OnbDivider] between them. */
@Composable
internal fun OnbCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        shape = RoundedCornerShape(CardRadius),
        color = MaterialTheme.colorScheme.surfaceBright,
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(content = content)
    }
}

/** A card row's frame: 56 dp tall at least; the caller fills it (see [OnbRowLead]). */
@Composable
internal fun OnbRow(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 16.dp, end = 14.dp, top = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** The icon and text of a card row; the caller adds what goes on the right. */
@Composable
internal fun RowScope.OnbRowLead(icon: ImageVector, title: String, sub: String? = null) {
    Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(22.dp))
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, fontSize = 15.sp, lineHeight = 20.sp, color = MaterialTheme.colorScheme.onSurface)
        if (sub != null) {
            Text(sub, fontSize = 12.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun OnbDivider() {
    HorizontalDivider(
        thickness = 0.5.dp,
        color = MaterialTheme.colorScheme.outlineVariant,
        modifier = Modifier.padding(start = 52.dp),
    )
}

/**
 * The filled accent button: Next, Agree, Start. [icon] sits before the label,
 * or after it when [trailing] (Next's arrow, pointing on).
 */
@Composable
internal fun RowScope.OnbFillButton(label: String, icon: ImageVector, onClick: () -> Unit, trailing: Boolean = false) {
    val haptics = LocalHapticFeedback.current
    Button(
        onClick = {
            haptics.performHapticFeedback(TAP_HAPTIC)
            onClick()
        },
        modifier = Modifier.weight(1f).heightIn(min = ButtonHeight),
    ) {
        ButtonContent(label, icon, trailing)
    }
}

/** The quiet tonal button (Disagree). */
@Composable
internal fun RowScope.OnbTonalButton(label: String, icon: ImageVector, onClick: () -> Unit) {
    val haptics = LocalHapticFeedback.current
    FilledTonalButton(
        onClick = {
            haptics.performHapticFeedback(TAP_HAPTIC)
            onClick()
        },
        modifier = Modifier.weight(1f).heightIn(min = ButtonHeight),
    ) {
        ButtonContent(label, icon, trailing = false)
    }
}

@Composable
private fun ButtonContent(label: String, icon: ImageVector, trailing: Boolean) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        if (!trailing) Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
        Text(label, fontSize = 16.sp, fontWeight = FontWeight.Medium)
        if (trailing) Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
    }
}
