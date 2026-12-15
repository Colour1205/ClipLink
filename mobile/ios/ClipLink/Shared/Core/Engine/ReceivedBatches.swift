import Foundation

/// One received item ready for the clipboard: the entry and, for a file, where
/// its bytes are.
public struct ReceivedMember: Equatable {
    public let entry: ClipboardEntry
    public let fileURL: URL?

    public init(entry: ClipboardEntry, fileURL: URL?) {
        self.entry = entry
        self.fileURL = fileURL
    }
}

/// Items copied together (`EntryBatch`) on their way to the clipboard. Each
/// member arrives as an entry of its own, a file's bytes later still; written
/// one by one, each write would replace the last. So a group is collected
/// until all `Count` members from the same sender are here with their bytes,
/// or nothing reached it for `quietTime`, and then goes on the clipboard in
/// ONE write, in `Index` order. Plain value, no clock and no I/O: the engine
/// drives it (SyncEngine+ReceivedBatches).
struct ReceivedBatches {
    /// A group nothing reached for this long goes on with what it has.
    static let quietTime: TimeInterval = 10

    /// A group that is done: complete, or quiet for `quietTime`.
    struct Collected: Equatable {
        /// The members that are here, in `Index` order.
        let members: [ReceivedMember]
        /// Members accepted for the clipboard that never got ready (a file
        /// whose bytes are still coming), in `Index` order.
        let missing: [ClipboardEntry]
        /// The clipboard generation and apply serial when the group opened:
        /// if either moved on since, something newer reached the clipboard.
        let generation: Int
        let serial: Int
    }

    private struct Group {
        let count: Int
        let generation: Int
        let serial: Int
        var lastActivity: Date
        var accepted: [Int: ClipboardEntry] = [:]
        var ready: [Int: ReceivedMember] = [:]
    }

    /// By sender and batch id.
    private var groups: [String: Group] = [:]

    var isEmpty: Bool { groups.isEmpty }

    static func key(of entry: ClipboardEntry) -> String? {
        entry.batch.map { "\(entry.deviceId)|\($0.id)" }
    }

    /// A group is being collected for this entry's batch.
    func isCollecting(_ entry: ClipboardEntry) -> Bool {
        Self.key(of: entry).map { groups[$0] != nil } ?? false
    }

    /// A member meant for the clipboard was received. The first one opens its
    /// group, which keeps `generation` and `serial`; later ones only join.
    mutating func accept(_ entry: ClipboardEntry, generation: Int, serial: Int, now: Date) {
        guard let batch = entry.batch, let key = Self.key(of: entry) else { return }
        var group = groups[key] ?? Group(count: batch.count, generation: generation, serial: serial, lastActivity: now)
        group.accepted[batch.index] = entry
        group.lastActivity = now
        groups[key] = group
    }

    /// A member of a group being collected is ready (with its bytes, for a
    /// file). The whole group once every member is, else nil: it waits.
    mutating func deliver(_ member: ReceivedMember, now: Date) -> Collected? {
        guard let batch = member.entry.batch, let key = Self.key(of: member.entry), var group = groups[key] else { return nil }
        group.ready[batch.index] = member
        group.lastActivity = now
        guard group.ready.count >= group.count else {
            groups[key] = group
            return nil
        }
        groups[key] = nil
        return Self.collected(group)
    }

    /// Something is still arriving for this entry's group (a file's bytes).
    mutating func touch(_ entry: ClipboardEntry, now: Date) {
        guard let key = Self.key(of: entry), groups[key] != nil else { return }
        groups[key]?.lastActivity = now
    }

    /// The groups nothing reached for `quietTime`, with what they have, the
    /// oldest first. They are no longer collected.
    mutating func takeQuiet(now: Date) -> [Collected] {
        let due = groups.filter { now.timeIntervalSince($0.value.lastActivity) >= Self.quietTime }
        guard !due.isEmpty else { return [] }
        for key in due.keys { groups[key] = nil }
        return due.values.sorted { $0.serial < $1.serial }.map(Self.collected)
    }

    mutating func removeAll() {
        groups.removeAll()
    }

    private static func collected(_ group: Group) -> Collected {
        let members = group.ready.keys.sorted().compactMap { group.ready[$0] }
        let missing = group.accepted.keys.sorted().filter { group.ready[$0] == nil }.compactMap { group.accepted[$0] }
        return Collected(members: members, missing: missing, generation: group.generation, serial: group.serial)
    }
}
