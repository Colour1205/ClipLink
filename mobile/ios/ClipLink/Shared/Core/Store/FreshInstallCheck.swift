import Foundation

/// What a launch does about the Keychain items an earlier install left behind.
///
/// iOS deletes an app's files when it is uninstalled but keeps its Keychain
/// items, so a reinstall would come back with the old identity and passcode
/// key. A marker file, deleted with the app, says this install has already
/// dealt with them. Installs from before the marker existed still have their
/// stored data or their consent: they only get the marker and keep their
/// identity.
struct FreshInstallCheck: Equatable {
    var marked: Bool
    /// ClipLink's storage folder exists, in the App Group or the pre-group place.
    var hasStoredData: Bool
    /// The privacy consent was given before this launch.
    var consentedBefore: Bool
    /// The Keychain answers now (it doesn't before the first unlock after boot).
    var keychainReadable: Bool

    enum Action: Equatable {
        case nothing
        case mark
        case clearKeychainThenMark
        /// Not safe to clear yet: no identity may be loaded until it is.
        case wait
    }

    var action: Action {
        if marked { return .nothing }
        if hasStoredData || consentedBefore { return .mark }
        return keychainReadable ? .clearKeychainThenMark : .wait
    }
}
