package io.uaena.cliplink

import io.uaena.cliplink.net.Limits
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The history's character budget: a quarter of the heap, never more than 256M characters. */
class StoredCharsTest {

    private val mib = 1024L * 1024

    @Test
    fun `a small heap gets a quarter of it`() {
        assertEquals(64 * mib, Limits.storedCharsFor(256 * mib))
        assertEquals(128 * mib, Limits.storedCharsFor(512 * mib))
    }

    @Test
    fun `a big heap, or none reported, stops at the ceiling`() {
        assertEquals(256 * mib, Limits.storedCharsFor(4096 * mib))
        assertEquals(256 * mib, Limits.storedCharsFor(Long.MAX_VALUE))
    }

    @Test
    fun `this process's budget follows its heap`() {
        assertTrue(Limits.MAX_STORED_CHARS <= Runtime.getRuntime().maxMemory() / 4)
        assertTrue(Limits.MAX_STORED_CHARS <= Limits.STORED_CHARS_CEILING)
    }
}
