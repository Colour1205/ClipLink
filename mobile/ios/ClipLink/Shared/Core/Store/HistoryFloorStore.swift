import Foundation

/// For each older peer that keeps 25 items (see `LegacyHistory`), the time of
/// the newest item removed here because that peer deleted it, in Unix
/// milliseconds: heads sent to it leave out everything that old, so a clear
/// there does not pull older items back. Shared with the Share extension like
/// the trust store, which sends heads too.
public final class HistoryFloorStore {
    private let file: JSONFile
    private let lock: StoreLock
    private var floors: [String: Int64]
    private var stamp: FileStamp?

    public init(directory: URL) {
        file = JSONFile(url: directory.appendingPathComponent("history_floors.json"))
        lock = StoreLock.shared(for: directory)
        floors = Self.load(file)
        stamp = file.stamp()
    }

    /// See TrustStore.reload.
    public func reload() {
        lock.withLock {
            guard file.stamp() != stamp else { return }
            floors = Self.load(file)
            stamp = file.stamp()
        }
    }

    public func floor(for peerId: String) -> Int64? {
        floors[peerId]
    }

    /// Keeps the later of the stored floor and `time`.
    public func raise(_ peerId: String, to time: Int64) {
        mutate {
            if let current = floors[peerId], current >= time { return false }
            floors[peerId] = time
            return true
        }
    }

    /// The peer keeps 100 items now, or is no longer paired. Asks the file,
    /// not this process's copy: the Share extension may have set one since.
    public func drop(_ peerId: String) {
        mutate { floors.removeValue(forKey: peerId) != nil }
    }

    private func mutate(_ body: () -> Bool) {
        lock.withLock {
            if file.stamp() != stamp { floors = Self.load(file) }
            if body() { save() }
            stamp = file.stamp()
        }
    }

    private static func load(_ file: JSONFile) -> [String: Int64] {
        let raw = file.read() as? [String: Any] ?? [:]
        var floors: [String: Int64] = [:]
        for (peerId, value) in raw {
            if let number = value as? NSNumber { floors[peerId] = number.int64Value }
        }
        return floors
    }

    private func save() {
        file.write(floors.mapValues { NSNumber(value: $0) })
    }
}
