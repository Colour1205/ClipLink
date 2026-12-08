import XCTest
@testable import ClipLinkCore

/// A history of 100 items (Round 2): a whole catch-up of 100 asked for in small
/// requests still shows as ONE stack, and a version 1 peer still gets only the
/// newest 25.
final class HistoryCapTests: XCTestCase {

    private var directories: [URL] = []
    private var engines: [SyncEngine] = []
    private let oneObject = NSObject()
    private var connectionOne: ObjectIdentifier { ObjectIdentifier(oneObject) }

    override func tearDown() {
        engines.forEach { $0.shutdown() }
        engines.removeAll()
        Thread.sleep(forTimeInterval: 0.1)
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories.removeAll()
        super.tearDown()
    }

    private final class Recorder: SyncEngineDelegate {
        private let lock = NSLock()
        private var entries: [ClipboardEntry] = []
        func syncEngine(_ engine: SyncEngine, didUpdate snapshot: EngineSnapshot) {}
        func syncEngine(_ engine: SyncEngine, didReceive entry: ClipboardEntry, fileURL: URL?) { lock.lock(); entries.append(entry); lock.unlock() }
        func syncEngine(_ engine: SyncEngine, notice: String) {}
        var received: [ClipboardEntry] { lock.lock(); defer { lock.unlock() }; return entries }
    }

    private func makeEngine() -> (engine: SyncEngine, recorder: Recorder) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-cap-\(UUID().uuidString)")
        directories.append(dir)
        let engine = SyncEngine(config: EngineConfig(storageDirectory: dir), identity: SoftwareIdentity(), secrets: MemorySecretStore())
        let recorder = Recorder()
        engine.delegate = recorder
        engines.append(engine)
        return (engine, recorder)
    }

    /// `count` text entries from `peer`, one second apart, newest first.
    private func newestFirst(_ count: Int, from peer: IdentitySigner, start: TimeInterval = 1_790_000_000) throws -> [ClipboardEntry] {
        try (0..<count).map {
            try EntrySigning.sign(content: "item \($0)", type: Wire.EntryType.text, identity: peer,
                                  timestamp: DotNetTimestamp.now(Date(timeIntervalSince1970: start + TimeInterval($0))))
        }.reversed()
    }

    func testTheHistoryHolds100() {
        XCTAssertEqual(Wire.historyCap, 100)
        XCTAssertEqual(Wire.v1HistoryLimit, 25)
        XCTAssertEqual(EntryBatch.maxCount, 100)
    }

    func testTheRestOfA100ItemSyncGoesInRequestsOfAtMost20KeysNewestFirst() {
        let keys = (1..<100).map { "k\($0)" }
        let requests = SyncEngine.restRequests(keys, sentAt: Date(), quiet: false)
        XCTAssertTrue(requests.allSatisfy { !$0.keys.isEmpty && $0.keys.count <= 20 })
        XCTAssertEqual(requests.flatMap(\.keys), keys, "in order, nothing lost")
        XCTAssertTrue(requests.allSatisfy { $0.keys.count <= Wire.maxKeysPerMessage }, "every one fits one message")
    }

    func testEveryAnswerOfOneSyncOf100FillsTheSameStack() throws {
        let (engine, recorder) = makeEngine()
        let peer = SoftwareIdentity()
        engine.trust.trust(peer.publicKeyBase64)
        let items = try newestFirst(100, from: peer)
        let rest = SyncEngine.restRequests(Array(items.dropFirst()).map(DeletedStore.key(of:)), sentAt: Date(), quiet: false)
        let first = HistoryRequest(keys: [DeletedStore.key(of: items[0])], convenience: true, sentAt: Date())

        engine.queue.sync {
            _ = engine.applyAnswer([items[0]], to: first, last: false, expectedSize: 100, from: peer.publicKeyBase64, connection: connectionOne)
            var offset = 1
            for (index, request) in rest.enumerated() {
                let answer = Array(items[offset..<(offset + request.keys.count)])
                offset += request.keys.count
                _ = engine.applyAnswer(answer, to: request, last: index == rest.count - 1, expectedSize: 100, from: peer.publicKeyBase64, connection: connectionOne)
            }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let snap = engine.queue.sync { engine.buildSnapshot() }
        XCTAssertEqual(snap.items.count, 100, "all of them kept")
        XCTAssertEqual(snap.groups.count, 1, "one stack for the whole sync, not one per answer")
        XCTAssertEqual(snap.groups.first?.memberIDs.count, 100)
        XCTAssertEqual(snap.groups.first?.frontID, HistoryStore.identity(of: items[0]), "the newest in front")
        XCTAssertNil(snap.groups.first?.expectedSize, "settled with the last answer")
        XCTAssertEqual(recorder.received.map(\.content), ["item 99"], "only C reaches the clipboard")
    }

    func testAVersion1PeerGetsOnlyTheNewest25() throws {
        let (engine, _) = makeEngine()
        let peer = SoftwareIdentity()
        engine.trust.trust(peer.publicKeyBase64)
        let items = try newestFirst(40, from: peer)
        engine.queue.sync { _ = engine.history.add(contentsOf: items) }
        let sent = engine.queue.sync { engine.historyBatchEntries() }
        XCTAssertEqual(sent.map(\.content), items.prefix(25).map(\.content))
        XCTAssertEqual(engine.queue.sync { engine.history.entries.count }, 40, "while this device keeps all of them")
    }
}
