import Foundation

/// Clears what an earlier install of ClipLink left in the Keychain, before
/// this install loads an identity (see `FreshInstallCheck`). Only the app runs
/// the wipe; the Share extension only marks a known upgrade (`markIfUpgrade`)
/// and otherwise waits for `isSettled`.
enum FreshInstall {
    struct NotYet: Error, CustomStringConvertible {
        var description: String { String(localized: "Unlock your device to start ClipLink.") }
    }

    static var isSettled: Bool {
        FileManager.default.fileExists(atPath: SharedContainer.installMarker.path)
    }

    /// Throws while the Keychain can't be cleared yet; no identity may be
    /// loaded until this returns.
    static func settle(consentedBefore: Bool) throws {
        let check = FreshInstallCheck(
            marked: isSettled,
            hasStoredData: SharedContainer.hasStoredData,
            consentedBefore: consentedBefore,
            keychainReadable: Keychain.isReadable
        )
        switch check.action {
        case .nothing:
            return
        case .mark:
            writeMarker()
        case .clearKeychainThenMark:
            guard Keychain.deleteAll() else { throw NotYet() }
            writeMarker()
        case .wait:
            throw NotYet()
        }
    }

    /// For the Share extension: an install from before the marker keeps its
    /// identity, so its marker can be written without the app. Never clears
    /// the Keychain; a fresh install still waits for the app.
    static func markIfUpgrade() {
        if !isSettled && SharedContainer.hasStoredData { writeMarker() }
    }

    /// A failed write is tried again at the next launch.
    private static func writeMarker() {
        let url = SharedContainer.installMarker
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: url)
    }
}
