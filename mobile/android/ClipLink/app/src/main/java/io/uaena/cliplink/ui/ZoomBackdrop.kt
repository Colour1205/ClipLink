package io.uaena.cliplink.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.unit.IntSize
import kotlin.math.roundToInt

/**
 * How much smaller the blurred copy of the page is drawn than the page. A blur
 * over the whole page at full size, redone on every frame of the zoom, was
 * most of each frame's GPU time (an emulator went from ~35 to ~116 ms a
 * frame with it); at a quarter of the size it is a sixteenth of the pixels,
 * and a blurred picture loses nothing by being scaled up.
 */
private const val BLUR_DOWNSCALE = 4f

/**
 * The page behind a zoom: blurred as the view grows over it, sharp again as
 * it shrinks - never faded. Under a view that covers it, not drawn at all:
 * nothing of it can be seen.
 *
 * The page is drawn sharp; the blur is a small copy of it,
 * blurred and scaled up over it, coming in as the blur does so the start of
 * the zoom shows the page as it is.
 */
@Composable
internal fun Modifier.zoomBackdrop(zoom: CardZoom, blurRadius: Float): Modifier {
    val page = rememberGraphicsLayer()
    val blurred = rememberGraphicsLayer()
    return this
        .graphicsLayer {
            alpha = if (zoom.coversPage) 0f else 1f
            clip = true
        }
        .drawWithContent {
            // The page is a layer of its own (the graphicsLayer below), so
            // recording it again on each frame of the zoom records only a
            // reference to it, not the whole page.
            page.record { this@drawWithContent.drawContent() }
            val level = zoom.backdrop.coerceIn(0f, 1f)
            // Over the sharp page sooner than it blurs, so the two are not
            // seen through each other (a doubled title) for long.
            val blurAlpha = (level * 2f).coerceAtMost(1f)
            // Once the blurred copy is opaque it hides the page whole (the
            // page is opaque, and the copy is scaled up past its edges), so
            // the page is not drawn at full size under it for nothing.
            if (blurAlpha < 1f) drawLayer(page)
            if (level <= 0f || zoom.coversPage) return@drawWithContent
            val small = IntSize(
                (size.width / BLUR_DOWNSCALE).roundToInt().coerceAtLeast(1),
                (size.height / BLUR_DOWNSCALE).roundToInt().coerceAtLeast(1),
            )
            // Scaled to fill the small copy exactly, not by a round 4: a
            // part-pixel left empty at its edge would show, scaled up, as a
            // see-through strip once the page under it is no longer drawn.
            val sx = small.width / size.width
            val sy = small.height / size.height
            val radius = blurRadius / BLUR_DOWNSCALE * level
            blurred.renderEffect = if (radius > 0f) BlurEffect(radius, radius, TileMode.Clamp) else null
            blurred.alpha = blurAlpha
            blurred.record(small) {
                scale(sx, sy, pivot = Offset.Zero) { drawLayer(page) }
            }
            scale(1f / sx, 1f / sy, pivot = Offset.Zero) { drawLayer(blurred) }
        }
        .graphicsLayer { }
}
