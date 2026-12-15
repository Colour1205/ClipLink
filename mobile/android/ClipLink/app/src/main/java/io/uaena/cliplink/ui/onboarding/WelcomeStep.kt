package io.uaena.cliplink.ui.onboarding

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.uaena.cliplink.R
import io.uaena.cliplink.ui.TAP_HAPTIC
import io.uaena.cliplink.ui.WEBSITE_HOST
import io.uaena.cliplink.ui.WEBSITE_URL
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.fluent.Link
import kotlinx.coroutines.delay

private val DeviceIcons = listOf(OnbIcons.Phone, OnbIcons.Tablet, OnbIcons.Laptop, OnbIcons.Desktop)
private val IconSize = 84.dp

/** The launcher icon's background (drawable/ic_launcher_background), which the foreground artwork sits on. */
private val IconBackground = Color(0xFF7D6758)

/** Step 1: the icon, the name, what it does, the kinds of device it links, and the website. */
@Composable
internal fun WelcomeStep(onNext: () -> Unit) {
    val shown = rememberShown()
    Column(
        Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        AppIcon(Modifier.fadeUp(shown, 0))
        Text(
            "ClipLink",
            fontSize = 28.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(top = 18.dp).fadeUp(shown, 1),
        )
        Text(
            "Copy on one device, paste on another",
            fontSize = 15.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 6.dp).fadeUp(shown, 2),
        )
        Row(Modifier.padding(top = 22.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            DeviceIcons.forEachIndexed { index, icon -> PoppingIcon(icon, index) }
        }
        // Quiet, between the device icons and Next: where to get ClipLink for
        // the other devices, just before moving on.
        WebsiteButton(Modifier.padding(top = 10.dp).fadeUp(shown, 3))
        Row(Modifier.fillMaxWidth().padding(top = 10.dp).fadeUp(shown, 4)) {
            OnbFillButton("Next", OnbIcons.Next, onNext, trailing = true)
        }
    }
}

/**
 * The launcher icon. An adaptive icon can't be painted as one image, so it is
 * put back together: the foreground artwork (108 dp, its safe zone the middle
 * 72) on the background colour, cut to the sheet's rounded square.
 */
@Composable
private fun AppIcon(modifier: Modifier) {
    Box(
        modifier
            .size(IconSize)
            .shadow(14.dp, RoundedCornerShape(22.dp))
            .clip(RoundedCornerShape(22.dp))
            .background(IconBackground),
        contentAlignment = Alignment.Center,
    ) {
        Image(
            painterResource(R.mipmap.ic_launcher_foreground),
            contentDescription = null,
            modifier = Modifier.requiredSize(IconSize * 108f / 72f),
        )
    }
}

/** A device kind's icon, springing in after the one before it. */
@Composable
private fun PoppingIcon(icon: ImageVector, index: Int) {
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        delay(240L + index * 80L)
        progress.animateTo(1f, spring(dampingRatio = 0.72f, stiffness = 300f))
    }
    Icon(
        icon,
        contentDescription = null,
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.size(30.dp).graphicsLayer {
            val p = progress.value
            val scale = 0.6f + 0.4f * p
            scaleX = scale
            scaleY = scale
            alpha = p.coerceIn(0f, 1f)
            translationY = (1f - p) * 10.dp.toPx()
        },
    )
}

/** The website's address; a tap opens it in the browser. */
@Composable
private fun WebsiteButton(modifier: Modifier) {
    val uriHandler = LocalUriHandler.current
    val haptics = LocalHapticFeedback.current
    TextButton(
        onClick = {
            haptics.performHapticFeedback(TAP_HAPTIC)
            // No browser to open it with: nothing to do, and no toast for it.
            runCatching { uriHandler.openUri(WEBSITE_URL) }
        },
        modifier = modifier,
    ) {
        Icon(Icons.Fluent.Link, contentDescription = null, modifier = Modifier.size(18.dp))
        Text(WEBSITE_HOST, fontSize = 14.sp, modifier = Modifier.padding(start = 8.dp))
    }
}
