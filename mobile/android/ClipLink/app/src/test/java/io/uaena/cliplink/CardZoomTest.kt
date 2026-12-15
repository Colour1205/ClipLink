package io.uaena.cliplink

import androidx.compose.ui.graphics.GraphicsLayerScope
import io.uaena.cliplink.ui.CardZoom
import io.uaena.cliplink.ui.ZoomSources
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * A view that has gone must look closed, never open: a frame can be drawn
 * before the view leaves the composition, and a gone view that still looked
 * open flashed the whole detail page up as its card finished closing.
 */
class CardZoomTest {
    private fun zoom() = CardZoom(CoroutineScope(Job()), ZoomSources())

    @Test
    fun aViewTakenAwayLooksClosedNotOpen() {
        val zoom = zoom()
        zoom.showAtRest("item:a")
        assertEquals(1f, zoom.p)
        zoom.drop()
        assertNull(zoom.shown)
        assertEquals(0f, zoom.p)
        assertEquals(0f, zoom.fade)
        assertEquals(1f, zoom.cover)
        assertEquals(0f, zoom.backdrop)
        assertFalse(zoom.barShown)
        assertFalse(zoom.flying)
    }

    @Test
    fun aGoneViewDrawsNothing() {
        val zoom = zoom()
        zoom.showAtRest("item:a")
        val layer = GraphicsLayerScope()
        zoom.applyTo(layer)
        assertEquals(1f, layer.alpha)
        zoom.drop()
        zoom.applyTo(layer)
        assertEquals(0f, layer.alpha)
    }

    @Test
    fun aViewShownAgainAfterGoingIsOpen() {
        val zoom = zoom()
        zoom.showAtRest("item:a")
        zoom.drop()
        zoom.showAtRest("item:b")
        val layer = GraphicsLayerScope()
        zoom.applyTo(layer)
        assertEquals(1f, layer.alpha)
        assertEquals(1f, zoom.p)
        assertEquals(1f, zoom.fade)
        assertEquals(0f, zoom.cover)
    }
}
