import Foundation

// The rules of LegacyPeers.swift, applied per link. Everything here runs on
// the engine queue.
extension SyncEngine {

    /// What a version 2 head to `link` lists, newest first: no file it can't
    /// take (see `BigFiles`), and to an older build that keeps 25 items only
    /// the newest 25 above its floor (see `LegacyHistory`).
    func headEntries(for link: PeerLink) -> [ClipboardEntry] {
        let offered = history.newestFirst.filter(link.mayOffer)
        guard link.keeps25 else { return offered }
        return LegacyHistory.headEntries(newestFirst: offered, floor: floors.floor(for: link.peerDeviceId))
    }

    /// `entries` leave history because `link` deleted them: an older build
    /// that keeps 25 items is not offered anything that old again.
    func raiseFloor(for link: PeerLink, removing entries: [ClipboardEntry]) {
        guard link.keeps25, let floor = LegacyHistory.floor(removing: entries) else { return }
        floors.raise(link.peerDeviceId, to: floor)
    }

    /// A peer that keeps 100 items now needs no floor.
    func forgetFloorIfUpgraded(_ link: PeerLink) {
        guard link.peerCaps.contains(Wire.Caps.history100) else { return }
        floors.drop(link.peerDeviceId)
    }

    /// Whether a stored file may be streamed to `link`: one over 1 GiB only to
    /// a peer that takes it (see `BigFiles`).
    func mayStream(hash wireHash: String, to link: PeerLink) -> Bool {
        link.takesBigFiles || !BigFiles.isBig(size: files.size(wireHash) ?? 0)
    }
}
