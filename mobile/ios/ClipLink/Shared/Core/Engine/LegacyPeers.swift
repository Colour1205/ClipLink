import Foundation

// What older builds can't take, told apart by the handshake's `Caps` (see
// `Wire.Caps`). Pure rules here; the engine applies them per link.

/// Older builds that speak version 2 keep 25 items. A head of 100 keys made
/// one of them fetch older items back after a Clear all there, 25 at a time:
/// so it is sent the newest 25 only, and nothing at or before its floor - the
/// newest item removed here because it deleted it (see HistoryFloorStore).
enum LegacyHistory {
    /// A version 2 peer whose handshake does not name history-100. A version 1
    /// peer has its own newest-25 path (see `Wire.v1HistoryLimit`).
    static func keeps25(protocolVersion: Int, caps: Set<String>) -> Bool {
        protocolVersion >= 2 && !caps.contains(Wire.Caps.history100)
    }

    /// What a head to such a peer lists, newest first: entries newer than
    /// `floor` (Unix milliseconds), then the newest `Wire.legacyHeadKeys`.
    static func headEntries(newestFirst entries: [ClipboardEntry], floor: Int64?) -> [ClipboardEntry] {
        let newer = floor.map { floor in entries.filter { HistoryHeadV2.unixMilliseconds(of: $0) > floor } } ?? entries
        return Array(newer.prefix(Wire.legacyHeadKeys))
    }

    /// The floor that removing `entries` sets: the newest of their times, in
    /// Unix milliseconds. Nil with none.
    static func floor(removing entries: [ClipboardEntry]) -> Int64? {
        entries.map(HistoryHeadV2.unixMilliseconds(of:)).max()
    }
}

/// Files over 1 GiB (`Wire.legacyMaxFileBytes`) go only to peers that name
/// big-files: older builds refuse them, and older iOS and Android ask for them
/// again and again, each time the whole file streamed for nothing.
enum BigFiles {
    static func isBig(size: Int64) -> Bool {
        size > Wire.legacyMaxFileBytes
    }

    /// A file entry whose FileSize is over the limit.
    static func isBig(_ entry: ClipboardEntry) -> Bool {
        guard entry.type == Wire.EntryType.file, let payload = FilePayload.parse(entry.content) else { return false }
        return isBig(size: payload.fileSize)
    }

    /// Whether a peer with these caps may be offered `entry`.
    static func mayOffer(_ entry: ClipboardEntry, caps: Set<String>) -> Bool {
        caps.contains(Wire.Caps.bigFiles) || !isBig(entry)
    }
}

extension PeerLink {
    /// An older version 2 build that keeps 25 items (see `LegacyHistory`).
    var keeps25: Bool { LegacyHistory.keeps25(protocolVersion: negotiatedProtocol, caps: peerCaps) }

    /// Takes files over 1 GiB (see `BigFiles`).
    var takesBigFiles: Bool { peerCaps.contains(Wire.Caps.bigFiles) }

    /// Whether this peer may be offered `entry` (see `BigFiles`).
    func mayOffer(_ entry: ClipboardEntry) -> Bool { BigFiles.mayOffer(entry, caps: peerCaps) }
}
