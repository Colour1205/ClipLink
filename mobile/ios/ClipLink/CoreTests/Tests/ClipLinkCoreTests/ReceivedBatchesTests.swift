import XCTest
@testable import ClipLinkCore

/// Items copied together on a peer go on this device's clipboard in ONE write:
/// the collecting itself (ReceivedBatches) and the engine around it.
final class ReceivedBatchesTests: XCTestCase {

    // MARK: - Helpers

    private var directories: [URL] = []
    private var engines: [SyncEngine] = []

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
        private var collected: [[ReceivedMember]] = []
        func syncEngine(_ engine: SyncEngine, didUpdate snapshot: EngineSnapshot) {}
        func syncEngine(_ engine: SyncEngine, didReceive entry: ClipboardEntry, fileURL: URL?) { lock.lock(); entries.append(entry); lock.unlock() }
        func syncEngine(_ engine: SyncEngine, notice: String) {}
        func syncEngine(_ engine: SyncEngine, didReceiveGroup members: [ReceivedMember]) { lock.lock(); collected.append(members); lock.unlock() }
        var received: [String] { lock.lock(); defer { lock.unlock() }; return entries.map(\.content) }
        var groups: [[String]] { lock.lock(); defer { lock.unlock() }; return collected.map { $0.map(\.entry.content) } }
    }

    /// Knows nothing of groups: gets what one-by-one writes left on the clipboard.
    private final class PlainRecorder: SyncEngineDelegate {
        private let lock = NSLock()
        private var entries: [ClipboardEntry] = []
        func syncEngine(_ engine: SyncEngine, didUpdate snapshot: EngineSnapshot) {}
        func syncEngine(_ engine: SyncEngine, didReceive entry: ClipboardEntry, fileURL: URL?) { lock.lock(); entries.append(entry); lock.unlock() }
        func syncEngine(_ engine: SyncEngine, notice: String) {}
        var received: [String] { lock.lock(); defer { lock.unlock() }; return entries.map(\.content) }
    }

    private func makeEngine(_ delegate: SyncEngineDelegate) -> SyncEngine {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-groups-\(UUID().uuidString)")
        directories.append(dir)
        let engine = SyncEngine(config: EngineConfig(storageDirectory: dir), identity: SoftwareIdentity(), secrets: MemorySecretStore())
        engine.delegate = delegate
        engines.append(engine)
        return engine
    }

    private func trustedPeer(_ engine: SyncEngine) -> SoftwareIdentity {
        let peer = SoftwareIdentity()
        engine.trust.trust(peer.publicKeyBase64)
        return peer
    }

    /// `count` text entries of one group from `peer`, in Index order.
    private func group(_ count: Int, from peer: IdentitySigner, id: String = "group", label: String = "part") throws -> [ClipboardEntry] {
        let tags = EntryBatch.tags(count: count, id: id)
        return try (0..<count).map { index in
            var entry = try EntrySigning.sign(content: "\(label) \(index)", type: Wire.EntryType.text, identity: peer)
            entry.batch = tags[index]
            return entry
        }
    }

    /// As a live `entry` message is taken in.
    private func live(_ engine: SyncEngine, _ entry: ClipboardEntry) {
        engine.queue.sync {
            if engine.history.add(entry) { engine.received(entry, apply: true, grouped: true) }
        }
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    private func member(_ id: String, _ index: Int, of count: Int, device: String = "d") -> ClipboardEntry {
        ClipboardEntry(content: "\(id)-\(index)", type: Wire.EntryType.text, deviceId: device, timestamp: "t", signature: "s\(id)\(index)",
                       batch: EntryBatch(id: id, index: index, count: count))
    }

    private func ready(_ entry: ClipboardEntry) -> ReceivedMember {
        ReceivedMember(entry: entry, fileURL: nil)
    }

    // MARK: - Collecting

    func testAGroupIsCollectedUntilEveryMemberIsReadyThenGivenInIndexOrder() {
        var batches = ReceivedBatches()
        let start = Date()
        let members = (0..<3).map { member("g", $0, of: 3) }
        for entry in members.reversed() { batches.accept(entry, generation: 4, serial: 9, now: start) }
        XCTAssertTrue(batches.isCollecting(members[0]))
        XCTAssertNil(batches.deliver(ready(members[2]), now: start))
        XCTAssertNil(batches.deliver(ready(members[0]), now: start))
        let done = batches.deliver(ready(members[1]), now: start)
        XCTAssertEqual(done?.members.map(\.entry.content), ["g-0", "g-1", "g-2"])
        XCTAssertEqual(done?.missing, [])
        XCTAssertEqual(done?.generation, 4)
        XCTAssertEqual(done?.serial, 9)
        XCTAssertTrue(batches.isEmpty, "no longer collected")
    }

    func testTheFirstMemberOpensTheGroupAndKeepsItsMarks() {
        var batches = ReceivedBatches()
        batches.accept(member("g", 0, of: 2), generation: 1, serial: 5, now: Date())
        batches.accept(member("g", 1, of: 2), generation: 2, serial: 6, now: Date())
        _ = batches.deliver(ready(member("g", 0, of: 2)), now: Date())
        let done = batches.deliver(ready(member("g", 1, of: 2)), now: Date())
        XCTAssertEqual(done?.generation, 1)
        XCTAssertEqual(done?.serial, 5)
    }

    func testTheSameIdFromAnotherSenderIsAnotherGroup() {
        var batches = ReceivedBatches()
        batches.accept(member("g", 0, of: 2, device: "a"), generation: 0, serial: 1, now: Date())
        XCTAssertFalse(batches.isCollecting(member("g", 0, of: 2, device: "b")))
        XCTAssertFalse(batches.isCollecting(ClipboardEntry(content: "x", type: Wire.EntryType.text, deviceId: "a", timestamp: "t")), "no batch: nothing to collect")
        XCTAssertNil(batches.deliver(ready(member("g", 1, of: 2, device: "b")), now: Date()), "not being collected")
    }

    func testAGroupNothingReachedFor10SecondsGoesOnWithWhatItHas() {
        var batches = ReceivedBatches()
        let start = Date()
        let members = (0..<3).map { member("g", $0, of: 3) }
        members.forEach { batches.accept($0, generation: 0, serial: 1, now: start) }
        _ = batches.deliver(ready(members[0]), now: start)
        _ = batches.deliver(ready(members[2]), now: start.addingTimeInterval(2))
        XCTAssertTrue(batches.takeQuiet(now: start.addingTimeInterval(11)).isEmpty, "10 s from the last thing that reached it")
        batches.touch(members[1], now: start.addingTimeInterval(11))
        XCTAssertTrue(batches.takeQuiet(now: start.addingTimeInterval(20)).isEmpty, "a file's bytes still coming count")
        let quiet = batches.takeQuiet(now: start.addingTimeInterval(21))
        XCTAssertEqual(quiet.map { $0.members.map(\.entry.content) }, [["g-0", "g-2"]])
        XCTAssertEqual(quiet.first?.missing.map(\.content), ["g-1"])
        XCTAssertTrue(batches.isEmpty)
    }

    // MARK: - The engine

    func testLiveItemsCopiedTogetherReachTheAppAsOneGroupInIndexOrder() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let parts = try group(3, from: peer)
        for entry in [parts[2], parts[0], parts[1]] { live(engine, entry) }
        settle()
        XCTAssertEqual(recorder.groups, [["part 0", "part 1", "part 2"]])
        XCTAssertEqual(recorder.received, [], "not one by one")
    }

    func testAnItemWithoutABatchStillGoesAtOnce() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        live(engine, try EntrySigning.sign(content: "alone", type: Wire.EntryType.text, identity: peer))
        settle()
        XCTAssertEqual(recorder.received, ["alone"])
        XCTAssertEqual(recorder.groups, [])
    }

    func testAGroupIsOnlyStoredWhenSomethingNewerReachedTheClipboardMeanwhile() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let parts = try group(2, from: peer)
        live(engine, parts[0])
        live(engine, try EntrySigning.sign(content: "newer", type: Wire.EntryType.text, identity: peer))
        live(engine, parts[1])
        settle()
        XCTAssertEqual(recorder.received, ["newer"])
        XCTAssertEqual(recorder.groups, [], "only stored")
        XCTAssertEqual(engine.queue.sync { engine.history.entries.count }, 3)
    }

    func testAGroupIsOnlyStoredWhenTheUserCopiedSomethingMeanwhile() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let parts = try group(2, from: peer)
        live(engine, parts[0])
        engine.noteClipboardGeneration(1)
        live(engine, parts[1])
        settle()
        XCTAssertEqual(recorder.groups, [])
        XCTAssertEqual(recorder.received, [])
    }

    func testANewerGroupWinsOverAnOlderOneStillWaiting() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let older = try group(2, from: peer, id: "older", label: "old")
        let newer = try group(2, from: peer, id: "newer", label: "new")
        live(engine, older[0])
        newer.forEach { live(engine, $0) }
        live(engine, older[1])
        settle()
        XCTAssertEqual(recorder.groups, [["new 0", "new 1"]])
    }

    func testAQuietGroupGoesWithTheMembersItHasAndALoneOneAsAnItem() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let three = try group(3, from: peer, id: "three", label: "of three")
        live(engine, three[0])
        live(engine, three[1])
        engine.queue.sync { engine.collectQuietGroups(now: Date().addingTimeInterval(ReceivedBatches.quietTime + 1)) }
        settle()
        XCTAssertEqual(recorder.groups, [["of three 0", "of three 1"]])

        let two = try group(2, from: peer, id: "two", label: "of two")
        live(engine, two[0])
        engine.queue.sync { engine.collectQuietGroups(now: Date().addingTimeInterval(ReceivedBatches.quietTime + 1)) }
        settle()
        XCTAssertEqual(recorder.received, ["of two 0"], "one member left: a plain item")
    }

    func testAFileOfAGroupThatIsStillComingWhenItGoesStaysOffTheClipboard() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let tags = EntryBatch.tags(count: 2, id: "mixed")
        let hash = String(repeating: "cd", count: 32)
        var file = try EntrySigning.sign(content: FilePayload(fileName: "big.bin", fileHash: hash, fileSize: 10).jsonString(),
                                         type: Wire.EntryType.file, identity: peer)
        file.batch = tags[0]
        var text = try EntrySigning.sign(content: "caption", type: Wire.EntryType.text, identity: peer)
        text.batch = tags[1]
        live(engine, file)
        live(engine, text)
        XCTAssertEqual(engine.queue.sync { engine.pendingFiles[FileStore.key(hash)]?.apply }, true, "its siblings do not beat it")
        engine.queue.sync { engine.collectQuietGroups(now: Date().addingTimeInterval(ReceivedBatches.quietTime + 1)) }
        settle()
        XCTAssertEqual(recorder.received, ["caption"])
        XCTAssertEqual(engine.queue.sync { engine.pendingFiles[FileStore.key(hash)]?.apply }, false, "it would replace the group when it lands")
    }

    func testADelegateThatKnowsNoGroupsGetsTheLastMember() throws {
        let recorder = PlainRecorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        try group(3, from: peer).forEach { live(engine, $0) }
        settle()
        XCTAssertEqual(recorder.received, ["part 2"])
    }

    func testOnlyALiveItemWaitsForItsGroup() throws {
        let recorder = Recorder()
        let engine = makeEngine(recorder)
        let peer = trustedPeer(engine)
        let parts = try group(2, from: peer)
        // What a sync puts on the clipboard (C) goes at once, Batch or not.
        engine.queue.sync {
            engine.history.add(parts[1])
            engine.received(parts[1], apply: true)
        }
        settle()
        XCTAssertEqual(recorder.received, ["part 1"])
        XCTAssertTrue(engine.queue.sync { engine.receivedBatches.isEmpty })
    }
}
