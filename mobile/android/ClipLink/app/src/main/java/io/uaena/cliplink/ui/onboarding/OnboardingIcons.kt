package io.uaena.cliplink.ui.onboarding

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/**
 * The first-launch sheet's line icons: the HarmonyOS app's onboarding glyphs
 * (resources/base/media/ic_onb_*.svg), the same strokes, so the sheet looks
 * alike on both. Drawn in black; Icon's tint colours them.
 */
internal object OnbIcons {
    val Phone by lazy { lineIcon("Phone", roundRect(7f, 3f, 10f, 18f, 2.5f), "M11 6h2") }
    val Tablet by lazy { lineIcon("Tablet", roundRect(3.5f, 4f, 17f, 16f, 2.5f), "M11 7h2") }
    val Laptop by lazy { lineIcon("Laptop", roundRect(5f, 5f, 14f, 10f, 1.5f), "M2.5 19h19") }
    val Desktop by lazy { lineIcon("Desktop", roundRect(3f, 4.5f, 18f, 12f, 2f), "M8.5 20h7M12 16.5V20") }
    val Lock by lazy { lineIcon("Lock", roundRect(5f, 10.5f, 14f, 10f, 2.5f), "M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5") }
    val NoAccount by lazy {
        lineIcon(
            "NoAccount",
            "M8.5 8a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0 -7 0",
            "M5 20c.8-3.6 3.7-5.5 7-5.5s6.2 1.9 7 5.5",
            "M4 4l16 16",
        )
    }
    val Clipboard by lazy { lineIcon("Clipboard", roundRect(5.5f, 4.5f, 13f, 16f, 2.5f), "M9 4.5h6v2.5H9z") }
    val Doc by lazy { lineIcon("Doc", "M7 3.5h7l4 4v13H7z", "M14 3.5v4h4M9.5 12h6M9.5 15.5h6") }
    val Send by lazy { lineIcon("Send", "M20 4L3.5 10.5l6.5 3 3 6.5z", "M10 13.5L20 4") }
    val Bell by lazy { lineIcon("Bell", "M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 1.5h-15z", "M10 20.5a2 2 0 0 0 4 0") }

    /** Wi-Fi waves over a dot: the devices on this network. Android only (local network access). */
    val Network by lazy {
        lineIcon(
            "Network",
            "M3.5 9.5a12 12 0 0 1 17 0",
            "M6.5 12.8a7.5 7.5 0 0 1 11 0",
            "M9.5 16a3 3 0 0 1 5 0",
            "M12 19.5h.01",
        )
    }

    /** The Next button's arrow; mirrored right to left. */
    val Next by lazy { lineIcon("Next", "M5 12h14", "M13 6l6 6-6 6", autoMirror = true) }
}

private const val VIEWPORT = 24f
private const val STROKE = 1.6f

private fun lineIcon(name: String, vararg paths: String, autoMirror: Boolean = false): ImageVector {
    val builder = ImageVector.Builder(
        name = "Onb.$name",
        defaultWidth = VIEWPORT.dp,
        defaultHeight = VIEWPORT.dp,
        viewportWidth = VIEWPORT,
        viewportHeight = VIEWPORT,
        autoMirror = autoMirror,
    )
    paths.forEach { data ->
        builder.addPath(
            pathData = addPathNodes(data),
            stroke = SolidColor(Color.Black),
            strokeLineWidth = STROKE,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        )
    }
    return builder.build()
}

/** SVG's <rect rx> as path data, which is all an ImageVector takes. */
private fun roundRect(x: Float, y: Float, w: Float, h: Float, r: Float): String {
    val right = x + w
    val bottom = y + h
    return "M${x + r} ${y}H${right - r}A$r $r 0 0 1 $right ${y + r}" +
        "V${bottom - r}A$r $r 0 0 1 ${right - r} ${bottom}" +
        "H${x + r}A$r $r 0 0 1 $x ${bottom - r}" +
        "V${y + r}A$r $r 0 0 1 ${x + r} ${y}Z"
}
