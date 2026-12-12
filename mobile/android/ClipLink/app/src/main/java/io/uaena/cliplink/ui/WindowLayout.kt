package io.uaena.cliplink.ui

import kotlin.math.floor
import kotlin.math.max

/**
 * How the shell lays itself out for a window size. Plain code with no Compose
 * in it, so the unit tests can run it. The thresholds are Material 3's window
 * size classes: width from 600dp is "medium" (a phone on its side, a tablet,
 * an open foldable), height under 480dp is "compact" (a phone on its side).
 */
data class WindowLayout(
    /** The tabs are a rail at the start edge, not a bar at the bottom. */
    val navigationRail: Boolean,
    /** Too short for a display-size title over a row of controls: headers shrink to one row. */
    val compactHeight: Boolean,
) {
    companion object {
        /** A phone held upright: the layout every screen was first drawn for. */
        val Portrait = WindowLayout(navigationRail = false, compactHeight = false)

        fun of(widthDp: Float, heightDp: Float) = WindowLayout(
            navigationRail = widthDp >= MEDIUM_WIDTH_DP,
            compactHeight = heightDp < MEDIUM_HEIGHT_DP,
        )
    }
}

/** Material 3's medium width class starts here. */
const val MEDIUM_WIDTH_DP = 600f

/** Material 3's medium height class starts here; below it a title row and a control row are too much. */
const val MEDIUM_HEIGHT_DP = 480f

/**
 * The widest a list card or a settings column gets (HarmonyOS's widest list
 * lane): wider than this a line of text is too long to read in one sweep.
 */
const val READABLE_MAX_DP = 640f

/** The widest a sub-page (pairing, Auto connect) gets, as HarmonyOS's sub-screens. */
const val SUB_PAGE_MAX_DP = 680f

/** A list's usual side padding, kept as the least when the list is capped. */
const val LIST_SIDE_PADDING_DP = 16f

/** A grid column's target width on a wide window (HarmonyOS's grid track). */
const val GRID_TRACK_DP = 200f

/** The most grid columns, however wide the window. */
const val MAX_GRID_COLUMNS = 8

/**
 * The side padding that keeps a list's cards [maxDp] wide at most, centred in
 * [widthDp]: the padding (not a narrower list) so the whole width still scrolls.
 */
fun readableSidePaddingDp(widthDp: Float, maxDp: Float = READABLE_MAX_DP): Float =
    max(LIST_SIDE_PADDING_DP, (widthDp - maxDp) / 2f)

/**
 * A grid column's target width on a short window (a phone on its side):
 * narrower than [GRID_TRACK_DP], so a card stays well under the window's
 * height and more than one row of them shows at a time.
 */
const val SHORT_GRID_TRACK_DP = 160f

/**
 * The Synced grid's columns for a content [widthDp]. Upright, two below the
 * medium width (a phone) and from there as many [GRID_TRACK_DP] columns as
 * fit, so cards never stretch across a tablet. On a [compactHeight] window
 * the columns are [SHORT_GRID_TRACK_DP] wide whatever the width: two wide
 * columns beside the rail would each be taller than the room under the header.
 */
fun syncedGridColumns(widthDp: Float, gapDp: Float, compactHeight: Boolean = false): Int {
    if (!compactHeight && widthDp < MEDIUM_WIDTH_DP) return 2
    val track = if (compactHeight) SHORT_GRID_TRACK_DP else GRID_TRACK_DP
    val fit = floor((widthDp - 2 * LIST_SIDE_PADDING_DP + gapDp) / (track + gapDp)).toInt()
    return fit.coerceIn(2, MAX_GRID_COLUMNS)
}
