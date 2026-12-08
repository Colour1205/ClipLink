package io.uaena.cliplink

import io.uaena.cliplink.engine.AutoConnect
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Auto connect switch: its first value, and when the passcode is used. */
class AutoConnectTest {

    @Test
    fun theFirstRunIsOnWhenAPasscodeIsStored() {
        assertTrue(AutoConnect.resolve(stored = null, hasPassphrase = true))
    }

    @Test
    fun theFirstRunIsOffWithoutAPasscode() {
        assertFalse(AutoConnect.resolve(stored = null, hasPassphrase = false))
    }

    @Test
    fun aStoredValueIsKeptWhateverThePasscode() {
        assertFalse(AutoConnect.resolve(stored = false, hasPassphrase = true))
        assertTrue(AutoConnect.resolve(stored = true, hasPassphrase = true))
        assertTrue(AutoConnect.resolve(stored = true, hasPassphrase = false))
    }

    @Test
    fun aStoredKeyTheKeystoreWontOpenStillCountsOnTheFirstRun() {
        assertTrue(AutoConnect.resolve(stored = null, hasPassphrase = false, hasStoredKey = true))
        assertFalse(AutoConnect.resolve(stored = null, hasPassphrase = false, hasStoredKey = false))
        assertFalse(AutoConnect.resolve(stored = false, hasPassphrase = false, hasStoredKey = true))
        // On, but the proof stays off until the key can be read.
        assertFalse(AutoConnect.usesPassphrase(autoConnect = true, hasPassphrase = false))
    }

    @Test
    fun thePasscodeIsUsedOnlyWhenOnAndStored() {
        assertTrue(AutoConnect.usesPassphrase(autoConnect = true, hasPassphrase = true))
        assertFalse(AutoConnect.usesPassphrase(autoConnect = false, hasPassphrase = true))
        assertFalse(AutoConnect.usesPassphrase(autoConnect = true, hasPassphrase = false))
        assertFalse(AutoConnect.usesPassphrase(autoConnect = false, hasPassphrase = false))
    }
}
