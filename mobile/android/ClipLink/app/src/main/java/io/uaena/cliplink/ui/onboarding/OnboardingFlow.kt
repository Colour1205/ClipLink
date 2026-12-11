package io.uaena.cliplink.ui.onboarding

/** The first-launch sheet's steps, in order. */
enum class OnboardingStep { Welcome, Consent, Permissions }

/** What the permissions step can ask for, one row each. */
enum class PermissionRow { Clipboard, Notifications, LocalNetwork }

/**
 * The first-launch sheet's rules, kept apart from the UI so they can be
 * tested. They follow the HarmonyOS app (ui/onboarding there).
 */
object OnboardingFlow {

    /**
     * Shown until the privacy policy is agreed to - on a fresh install and,
     * once, on an install from before the sheet existed, which has never
     * agreed either. The same rule as HarmonyOS.
     */
    fun shouldShow(privacyAgreed: Boolean): Boolean = !privacyAgreed

    /**
     * Back inside the sheet: from the consent step to the welcome. Null where
     * the sheet does not take it: on the welcome the system's back leaves the
     * app as usual (nothing was agreed to), and on the permissions step it is
     * swallowed, since the consent behind it is already given.
     */
    fun backFrom(step: OnboardingStep): OnboardingStep? = when (step) {
        OnboardingStep.Welcome -> null
        OnboardingStep.Consent -> OnboardingStep.Welcome
        OnboardingStep.Permissions -> OnboardingStep.Permissions
    }

    /**
     * The rows the permissions step shows. Local network access is a runtime
     * permission only from Android 17 (API 37); before that it is implied by
     * INTERNET, so there is nothing to ask.
     */
    fun permissionRows(sdkInt: Int): List<PermissionRow> = buildList {
        add(PermissionRow.Clipboard)
        add(PermissionRow.Notifications)
        if (sdkInt >= LOCAL_NETWORK_PERMISSION_SDK) add(PermissionRow.LocalNetwork)
    }

    /**
     * Send clipboard on open, once the policy is agreed to. The consent step
     * says the clipboard is read only after it is allowed, and the setting
     * defaults to on, so a setting nobody ever chose starts off and the
     * permissions step's Allow turns it on. One the user did choose (an
     * install from before the sheet) is kept.
     */
    fun autoCaptureAfterAgree(chosen: Boolean, current: Boolean): Boolean = chosen && current

    private const val LOCAL_NETWORK_PERMISSION_SDK = 37
}
