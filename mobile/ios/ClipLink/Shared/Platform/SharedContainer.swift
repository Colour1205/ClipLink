import Foundation

/// Storage shared by the app and its Share extension. Both run the same sync
/// engine over the same history, trust store and file blobs, so the App Group
/// container is the single home for all of it.
enum SharedContainer {
    static let appGroupID = "group.io.uaena.ClipLink"

    /// Nil when the App Group entitlement isn't provisioned (e.g. signing not
    /// set up for the group yet) - the app then falls back to its own sandbox
    /// and the Share extension can't work.
    static var groupURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var isAvailable: Bool { groupURL != nil }

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Where the engine kept its files before the App Group existed.
    private static var legacyDirectory: URL {
        applicationSupport.appendingPathComponent("ClipLink", isDirectory: true)
    }

    private static var groupDirectory: URL? {
        groupURL?.appendingPathComponent("ClipLink", isDirectory: true)
    }

    /// An earlier run of this install, or of a version from before the
    /// install marker, has made the engine's storage folder.
    static var hasStoredData: Bool {
        [groupDirectory, legacyDirectory].compactMap { $0 }
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Present once this install has cleared what an earlier one left in the
    /// Keychain (see FreshInstall). Deleted with the app, like the rest.
    static var installMarker: URL {
        (groupURL ?? applicationSupport).appendingPathComponent("install_marker")
    }

    /// Where the engine keeps its files. The app migrates anything it stored
    /// before the App Group existed (Application Support/ClipLink) on first use.
    static func storageDirectory(migrateLegacy: Bool) -> URL {
        let fm = FileManager.default
        let legacy = legacyDirectory
        guard let dir = groupDirectory else {
            prepare(legacy)
            return legacy
        }
        prepare(dir)
        if migrateLegacy, fm.fileExists(atPath: legacy.path),
           !fm.fileExists(atPath: dir.appendingPathComponent("history.json").path),
           !fm.fileExists(atPath: dir.appendingPathComponent("trusted_devices.json").path) {
            for item in (try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? [] {
                let target = dir.appendingPathComponent(item.lastPathComponent)
                try? fm.removeItem(at: target)
                try? fm.moveItem(at: item, to: target)
            }
            try? fm.removeItem(at: legacy)
        }
        return dir
    }

    /// Created, and excluded from backups: history holds clipboard contents,
    /// and trust/identity-bound state is meaningless on another device.
    private static func prepare(_ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var url = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
