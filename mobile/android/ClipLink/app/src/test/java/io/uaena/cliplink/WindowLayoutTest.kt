package io.uaena.cliplink

import io.uaena.cliplink.ui.READABLE_MAX_DP
import io.uaena.cliplink.ui.WindowLayout
import io.uaena.cliplink.ui.collapsedOffset
import io.uaena.cliplink.ui.readableSidePaddingDp
import io.uaena.cliplink.ui.syncedGridColumns
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Where the tabs go, how tall headers are, and how wide lists get, for a window size. */
class WindowLayoutTest {

    @Test
    fun `an upright phone keeps the bottom bar and the full headers`() {
        val layout = WindowLayout.of(widthDp = 411f, heightDp = 891f)
        assertFalse(layout.navigationRail)
        assertFalse(layout.compactHeight)
        assertEquals(WindowLayout.Portrait, layout)
    }

    @Test
    fun `a phone on its side gets the rail and compact headers`() {
        // The user's phone: 2000x927 px at about 450 dpi.
        val layout = WindowLayout.of(widthDp = 711f, heightDp = 330f)
        assertTrue(layout.navigationRail)
        assertTrue(layout.compactHeight)
    }

    @Test
    fun `a tablet held upright gets the rail but keeps the full headers`() {
        val layout = WindowLayout.of(widthDp = 800f, heightDp = 1280f)
        assertTrue(layout.navigationRail)
        assertFalse(layout.compactHeight)
    }

    @Test
    fun `the rail starts at Material's medium width`() {
        assertFalse(WindowLayout.of(599.9f, 900f).navigationRail)
        assertTrue(WindowLayout.of(600f, 900f).navigationRail)
    }

    @Test
    fun `headers go compact below Material's medium height`() {
        assertTrue(WindowLayout.of(900f, 479.9f).compactHeight)
        assertFalse(WindowLayout.of(900f, 480f).compactHeight)
    }

    @Test
    fun `a list narrower than the readable width keeps its usual padding`() {
        assertEquals(16f, readableSidePaddingDp(411f), 0f)
        assertEquals(16f, readableSidePaddingDp(READABLE_MAX_DP), 0f)
    }

    @Test
    fun `a wide list is centred at the readable width`() {
        val width = 1280f
        val side = readableSidePaddingDp(width)
        assertEquals(READABLE_MAX_DP, width - 2 * side, 0.01f)
    }

    @Test
    fun `the grid has two columns on a phone either way up`() {
        assertEquals(2, syncedGridColumns(411f, 12f))
        // Beside the rail on a phone on its side.
        assertEquals(2, syncedGridColumns(567f, 12f))
    }

    @Test
    fun `a wider grid adds columns rather than stretching them`() {
        assertEquals(3, syncedGridColumns(700f, 12f))
        assertEquals(5, syncedGridColumns(1100f, 12f))
    }

    @Test
    fun `a short window gets narrower columns so a card fits under the header`() {
        // The user's phone on its side, beside the rail; and a taller-dpi landscape phone.
        assertEquals(3, syncedGridColumns(567f, 12f, compactHeight = true))
        assertEquals(4, syncedGridColumns(780f, 12f, compactHeight = true))
        // Never fewer than two, even in a narrow split-screen window.
        assertEquals(2, syncedGridColumns(300f, 12f, compactHeight = true))
    }

    @Test
    fun `the grid never has more than eight columns`() {
        assertEquals(8, syncedGridColumns(4000f, 12f))
    }

    @Test
    fun `a collapsing header moves no further than its own height`() {
        assertEquals(-30f, collapsedOffset(0f, -30f, 100), 0f)
        assertEquals(-100f, collapsedOffset(-80f, -50f, 100), 0f)
        assertEquals(0f, collapsedOffset(-20f, 50f, 100), 0f)
    }
}
