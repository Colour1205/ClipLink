import XCTest
@testable import ClipLinkCore

/// What older builds can't take (compat C1/C2): the 25-item head with its
/// floor, files over 1 GiB, and the floors kept on disk.
final class LegacyPeersTests: XCTestCase {

    private func entry(at seconds: TimeInterval, _ content: String = "x") -> ClipboardEntry {
        ClipboardEntry(content: content, type: Wire.EntryType.text, deviceId: "D",
                       timestamp: DotNetTimestamp.now(Date(timeIntervalSince1970: seconds)), signature: "sig-\(content)")
    }

    private func file(size: Int64) -> ClipboardEntry {
        let payload = FilePayload(fileName: "f.bin", fileHash: String(repeating: "a", count: 64), fileSize: size)
        return ClipboardEntry(content: payload.jsonString(), type: Wire.EntryType.file, deviceId: "D", timestamp: DotNetTimestamp.now(), signature: "sig-file")
    }

    func testOnlyAVersion2PeerWithoutHistory100Keeps25() {
        XCTAssertTrue(LegacyHistory.keeps25(protocolVersion: 2, caps: []))
        XCTAssertTrue(LegacyHistory.keeps25(protocolVersion: 2, caps: ["file-ack"]), "Windows 2.3 and older name file-ack only")
        XCTAssertFalse(LegacyHistory.keeps25(protocolVersion: 2, caps: ["file-ack", "history-100"]))
        XCTAssertFalse(LegacyHistory.keeps25(protocolVersion: 1, caps: []), "version 1 has its own newest-25 path")
    }

    func testTheHeadToAnOlderPeerIsCutTo25AboveItsFloor() {
        let newestFirst = (0..<40).reversed().map { entry(at: 1_790_000_000 + TimeInterval($0), "\($0)") }
        XCTAssertEqual(LegacyHistory.headEntries(newestFirst: newestFirst, floor: nil).map(\.content), (15..<40).reversed().map { "\($0)" })

        // Items 30-39 were deleted there: nothing at or before the newest of them.
        let floor = HistoryHeadV2.unixMilliseconds(of: newestFirst[0])
        XCTAssertEqual(LegacyHistory.headEntries(newestFirst: Array(newestFirst.dropFirst(10)), floor: floor), [])

        // Something newer than the floor still goes.
        let newer = entry(at: 1_790_000_100, "new")
        XCTAssertEqual(LegacyHistory.headEntries(newestFirst: [newer] + newestFirst.dropFirst(10), floor: floor).map(\.content), ["new"])
        // At the floor exactly is left out too.
        XCTAssertEqual(LegacyHistory.headEntries(newestFirst: [newestFirst[0]], floor: floor), [])
    }

    func testTheFloorIsTheNewestRemovedTime() {
        let a = entry(at: 1_790_000_000, "a")
        let b = entry(at: 1_790_000_050, "b")
        XCTAssertEqual(LegacyHistory.floor(removing: [b, a]), HistoryHeadV2.unixMilliseconds(of: b))
        XCTAssertNil(LegacyHistory.floor(removing: []))
    }

    func testOnlyFilesOver1GiBAreBig() {
        XCTAssertFalse(BigFiles.isBig(file(size: 1 << 30)), "exactly 1 GiB: older builds took it")
        XCTAssertTrue(BigFiles.isBig(file(size: (1 << 30) + 1)))
        XCTAssertFalse(BigFiles.isBig(entry(at: 0)), "not a file")
        XCTAssertFalse(BigFiles.mayOffer(file(size: 3 << 30), caps: ["file-ack", "history-100"]))
        XCTAssertTrue(BigFiles.mayOffer(file(size: 3 << 30), caps: ["big-files"]))
        XCTAssertTrue(BigFiles.mayOffer(file(size: 10), caps: []))
    }

    func testFloorsOnlyRiseAndSurviveARestart() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-floors-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryFloorStore(directory: dir)
        XCTAssertNil(store.floor(for: "P"))
        store.raise("P", to: 200)
        store.raise("P", to: 100)
        XCTAssertEqual(store.floor(for: "P"), 200, "a lower floor never replaces a higher")
        store.raise("Q", to: 1_790_000_000_123)
        XCTAssertEqual(HistoryFloorStore(directory: dir).floor(for: "Q"), 1_790_000_000_123, "kept on disk, to the millisecond")

        store.drop("P")
        XCTAssertNil(store.floor(for: "P"))
        XCTAssertNil(HistoryFloorStore(directory: dir).floor(for: "P"))
        XCTAssertEqual(HistoryFloorStore(directory: dir).floor(for: "Q"), 1_790_000_000_123)
    }

    /// The app and the Share extension each hold a copy: a floor the other
    /// process set is still dropped, and raising never loses the other's.
    func testAFloorSetByTheOtherProcessIsStillDropped() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-floors-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = HistoryFloorStore(directory: dir)
        let share = HistoryFloorStore(directory: dir)
        share.raise("P", to: 300)
        app.raise("Q", to: 100)
        XCTAssertEqual(HistoryFloorStore(directory: dir).floor(for: "P"), 300, "the app's write kept the extension's floor")
        app.drop("P")
        XCTAssertNil(HistoryFloorStore(directory: dir).floor(for: "P"))
        XCTAssertEqual(HistoryFloorStore(directory: dir).floor(for: "Q"), 100)
    }
}
