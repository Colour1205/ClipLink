package io.uaena.cliplink

import io.uaena.cliplink.ui.onboarding.OnboardingFlow
import io.uaena.cliplink.ui.onboarding.OnboardingStep
import io.uaena.cliplink.ui.onboarding.PermissionRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The first-launch sheet: when it shows, where back goes, which permissions it lists, and the clipboard switch at Agree. */
class OnboardingFlowTest {

    @Test
    fun showsUntilThePrivacyPolicyIsAgreedTo() {
        assertTrue(OnboardingFlow.shouldShow(privacyAgreed = false))
        assertFalse(OnboardingFlow.shouldShow(privacyAgreed = true))
    }

    @Test
    fun theStepsGoWelcomeConsentPermissions() {
        assertEquals(
            listOf(OnboardingStep.Welcome, OnboardingStep.Consent, OnboardingStep.Permissions),
            OnboardingStep.entries.toList(),
        )
    }

    @Test
    fun backFromTheConsentGoesToTheWelcome() {
        assertEquals(OnboardingStep.Welcome, OnboardingFlow.backFrom(OnboardingStep.Consent))
    }

    @Test
    fun backOnTheWelcomeIsLeftToTheSystem() {
        assertNull(OnboardingFlow.backFrom(OnboardingStep.Welcome))
    }

    @Test
    fun backOnThePermissionsStaysThere() {
        assertEquals(OnboardingStep.Permissions, OnboardingFlow.backFrom(OnboardingStep.Permissions))
    }

    @Test
    fun localNetworkIsAskedForOnlyFromAndroid17() {
        assertEquals(
            listOf(PermissionRow.Clipboard, PermissionRow.Notifications),
            OnboardingFlow.permissionRows(sdkInt = 36),
        )
        assertEquals(
            listOf(PermissionRow.Clipboard, PermissionRow.Notifications, PermissionRow.LocalNetwork),
            OnboardingFlow.permissionRows(sdkInt = 37),
        )
    }

    @Test
    fun anUnchosenClipboardSwitchStartsOffAtAgree() {
        assertFalse(OnboardingFlow.autoCaptureAfterAgree(chosen = false, current = true))
    }

    @Test
    fun aChosenClipboardSwitchIsKeptAtAgree() {
        assertTrue(OnboardingFlow.autoCaptureAfterAgree(chosen = true, current = true))
        assertFalse(OnboardingFlow.autoCaptureAfterAgree(chosen = true, current = false))
    }
}
