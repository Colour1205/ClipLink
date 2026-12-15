package io.uaena.cliplink

import io.uaena.cliplink.ui.AutoConnectSwitch
import io.uaena.cliplink.ui.AutoConnectToggle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Auto connect page's switch: when it asks for a passcode, and when the passcode section shows. */
class AutoConnectSwitchTest {

    @Test
    fun turningOnWithAPasscodeEnables() {
        assertEquals(AutoConnectToggle.Enable, AutoConnectSwitch.toggle(on = true, hasPassphrase = true))
    }

    @Test
    fun turningOnWithoutAPasscodeAsksForOne() {
        assertEquals(AutoConnectToggle.AskPasscode, AutoConnectSwitch.toggle(on = true, hasPassphrase = false))
    }

    @Test
    fun turningOffDisablesWhateverThePasscode() {
        assertEquals(AutoConnectToggle.Disable, AutoConnectSwitch.toggle(on = false, hasPassphrase = true))
        assertEquals(AutoConnectToggle.Disable, AutoConnectSwitch.toggle(on = false, hasPassphrase = false))
    }

    @Test
    fun theSwitchReadsOnOnlyWithAPasscodeOrWhileAsking() {
        assertTrue(AutoConnectSwitch.shownOn(autoConnect = true, hasPassphrase = true, asking = false))
        assertTrue(AutoConnectSwitch.shownOn(autoConnect = false, hasPassphrase = false, asking = true))
        assertFalse(AutoConnectSwitch.shownOn(autoConnect = true, hasPassphrase = false, asking = false))
        assertFalse(AutoConnectSwitch.shownOn(autoConnect = false, hasPassphrase = true, asking = false))
    }

    @Test
    fun thePasscodeSectionShowsOnlyWhileTheSwitchReadsOn() {
        assertTrue(AutoConnectSwitch.showsPasscode(shownOn = true))
        assertFalse(AutoConnectSwitch.showsPasscode(shownOn = false))
    }

    @Test
    fun theAskStaysOpenUntilAutoConnectIsOnWithAPasscode() {
        // Set tapped, key still deriving: nothing stored yet.
        assertTrue(AutoConnectSwitch.stillAsking(asking = true, autoConnect = false, hasPassphrase = false))
        // Passcode stored, the switch not stored on yet.
        assertTrue(AutoConnectSwitch.stillAsking(asking = true, autoConnect = false, hasPassphrase = true))
        assertFalse(AutoConnectSwitch.stillAsking(asking = true, autoConnect = true, hasPassphrase = true))
        assertFalse(AutoConnectSwitch.stillAsking(asking = false, autoConnect = false, hasPassphrase = false))
    }
}
