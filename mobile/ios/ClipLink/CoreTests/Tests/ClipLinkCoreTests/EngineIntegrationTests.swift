import CryptoKit
import Network
import XCTest
@testable import ClipLinkCore

/// Two complete engines talking over real sockets on loopback: discovery
/// beacons, handshake, trust, sync, history catch-up and file streaming.
final class EngineIntegrationTests: XCTestCase {

    final class Recorder: SyncEngineDelegate {
        private let lock = NSLock()
        // Written on the main queue: read only through the locked accessors.
        private var snapshot = EngineSnapshot()
        private(set) var received: [(ClipboardEntry, URL?)] = []
        private(set) var notices: [String] = []

        func syncEngine(_ engine: SyncEngine, didUpdate snapshot: EngineSnapshot) {
            lock.lock(); self.snapshot = snapshot; lock.unlock()
        }
        func syncEngine(_ engine: SyncEngine, didReceive entry: ClipboardEntry, fileURL: URL?) {
            lock.lock(); received.append((entry, fileURL)); lock.unlock()
        }
        func syncEngine(_ engine: SyncEngine, notice: String) {
            lock.lock(); notices.append(notice); lock.unlock()
        }
        var connectedCount: Int { lock.lock(); defer { lock.unlock() }; return snapshot.connectedCount }
        var receivedEntries: [(ClipboardEntry, URL?)] { lock.lock(); defer { lock.unlock() }; return received }
        var items: [SyncedItem] { lock.lock(); defer { lock.unlock() }; return snapshot.items }
        var pairingRequest: PairingRequest? { lock.lock(); defer { lock.unlock() }; return snapshot.pairingRequest }
        var devices: [DeviceRow] { lock.lock(); defer { lock.unlock() }; return snapshot.devices }
        var pairingRequests: [PairingRequest] { lock.lock(); defer { lock.unlock() }; return snapshot.pairingRequests }
        func device(_ id: String) -> DeviceRow? { devices.first { $0.deviceId == id } }
        var hasPassphrase: Bool { lock.lock(); defer { lock.unlock() }; return snapshot.hasPassphrase }
        var autoConnect: Bool { lock.lock(); defer { lock.unlock() }; return snapshot.autoConnect }
        var running: Bool { lock.lock(); defer { lock.unlock() }; return snapshot.network.running }
    }

    struct Node {
        let engine: SyncEngine
        let recorder: Recorder
        let dir: URL
    }

    private var nodes: [Node] = []
    private static var portBase: UInt16 = 49600

    override func tearDown() {
        for node in nodes {
            node.engine.shutdown()
            try? FileManager.default.removeItem(at: node.dir)
        }
        nodes.removeAll()
        Thread.sleep(forTimeInterval: 0.3)
        super.tearDown()
    }

    /// Two nodes wired to beacon each other directly on 127.0.0.1.
    private func makePair(configureA: ((inout EngineConfig) -> Void)? = nil, configureB: ((inout EngineConfig) -> Void)? = nil) -> (Node, Node) {
        let base = Self.portBase
        Self.portBase += 10
        func node(listen: UInt16, peer: UInt16, configure: ((inout EngineConfig) -> Void)?) -> Node {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-test-\(UUID().uuidString)")
            var config = EngineConfig(storageDirectory: dir)
            config.listenPort = listen
            config.discoveryPort = listen + 1
            config.peerPort = peer
            config.peerDiscoveryPort = peer + 1
            config.enableBroadcast = false
            config.enableSweeps = false
            config.extraBeaconTargets = ["127.0.0.1"]
            configure?(&config)
            if ProcessInfo.processInfo.environment["CLIPLINK_TEST_LOG"] != nil {
                let tag = String(listen)
                config.logSink = { print("[engine \(tag)] \($0)") }
            }
            let engine = SyncEngine(config: config, identity: SoftwareIdentity(), secrets: MemorySecretStore())
            let recorder = Recorder()
            engine.delegate = recorder
            let n = Node(engine: engine, recorder: recorder, dir: dir)
            nodes.append(n)
            return n
        }
        return (node(listen: base, peer: base + 4, configure: configureA), node(listen: base + 4, peer: base, configure: configureB))
    }

    private func wait(_ what: String, timeout: TimeInterval = 20, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("timed out waiting for: \(what)")
    }

    private func setPasscode(_ node: Node, _ code: String) {
        let done = expectation(description: "passcode")
        node.engine.setPassphrase(code) { ok in
            XCTAssertTrue(ok)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testPasscodeAutoPairsThenSyncsTextImageAndFile() throws {
        let (a, b) = makePair()
        setPasscode(a, "  correct horse  ") // trimmed like every other platform
        setPasscode(b, "correct horse")
        a.engine.enterForeground()
        b.engine.enterForeground()

        wait("both connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }

        // Text A -> B
        a.engine.sendText("hello from A é 🌍\nline two")
        wait("B received text") { b.recorder.receivedEntries.contains { $0.0.content == "hello from A é 🌍\nline two" } }

        // Image B -> A (inline base64)
        let png = Data((0..<5000).map { UInt8($0 % 251) })
        b.engine.sendImage(png: png)
        wait("A received image") { a.recorder.receivedEntries.contains { $0.0.type == "image" } }
        XCTAssertEqual(Data(base64Encoded: a.recorder.receivedEntries.first { $0.0.type == "image" }!.0.content), png)

        // File A -> B, several chunks
        let bytes = Data((0..<(Wire.fileChunkSize * 3 + 1234)).map { _ in UInt8.random(in: 0...255) })
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).bin")
        try bytes.write(to: source)
        let sent = expectation(description: "file sent")
        a.engine.sendFile(at: source, name: "report.bin", moveIntoStore: false) { result in
            if case .sent = result { sent.fulfill() } else { XCTFail("\(result)") }
        }
        wait(for: [sent], timeout: 10)
        wait("B received file") { b.recorder.receivedEntries.contains { $0.0.type == "file" && $0.1 != nil } }
        let fileURL = b.recorder.receivedEntries.first { $0.0.type == "file" }!.1!
        XCTAssertEqual(try Data(contentsOf: fileURL), bytes)
        let payload = FilePayload.parse(b.recorder.receivedEntries.first { $0.0.type == "file" }!.0.content)!
        XCTAssertEqual(payload.fileName, "report.bin")
        XCTAssertEqual(payload.fileHash, payload.fileHash.uppercased(), "iOS sends uppercase hashes (Windows echo check)")
        XCTAssertEqual(payload.fileSize, Int64(bytes.count))
    }

    /// The passcode can be set, changed and cleared at any time - any length
    /// that isn't blank - and the very next beacon and handshake carry the new
    /// state. Clearing it keeps the devices that are already trusted.
    func testPasscodeCanBeSetChangedAndClearedAnyTime() throws {
        let (a, b) = makePair()
        // The proof A's next beacon and next handshake would carry.
        func proofs() -> (beacon: String?, handshake: String?) {
            a.engine.queue.sync { () -> (beacon: String?, handshake: String?) in
                let beacon = Beacon.parse(String(decoding: a.engine.currentBeacon(), as: UTF8.self), senderIP: "127.0.0.1")
                let handshake = a.engine.handshakeContext().passphraseKey.map { PassphraseAuth.proof(key: $0, deviceId: a.engine.ownId) }
                return (beacon?.proof, handshake)
            }
        }
        func expected(_ code: String) -> String {
            PassphraseAuth.proof(key: PassphraseAuth.deriveKey(passphrase: code), deviceId: a.engine.ownId)
        }
        XCTAssertNil(proofs().beacon)
        XCTAssertNil(proofs().handshake)

        setPasscode(a, "7") // no minimum length
        let short = expected("7")
        XCTAssertEqual(proofs().beacon, short)
        XCTAssertEqual(proofs().handshake, short)

        setPasscode(a, "  new code ") // changed without a restart, trimmed
        let changed = expected("new code")
        XCTAssertEqual(proofs().beacon, changed)
        XCTAssertEqual(proofs().handshake, changed)

        // The changed passcode is the one that pairs.
        setPasscode(b, "new code")
        a.engine.enterForeground()
        b.engine.enterForeground()
        wait("both connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }

        a.engine.clearPassphrase()
        XCTAssertNil(proofs().beacon)
        XCTAssertNil(proofs().handshake)
        wait("A shows the passcode off") { !a.recorder.hasPassphrase }
        XCTAssertTrue(a.engine.queue.sync { a.engine.trust.isTrusted(b.engine.ownId) }, "clearing never untrusts")
        XCTAssertTrue(a.engine.queue.sync { a.engine.handshakeContext().trusted.contains(b.engine.ownId) })

        // ... and it can be set again straight away.
        setPasscode(a, "again")
        XCTAssertEqual(proofs().beacon, expected("again"))
    }

    /// Auto connect off: beacons and handshakes carry no proof and nobody is
    /// trusted on sight, but the passcode stays, and turning it on again pairs
    /// with no retyping.
    func testAutoConnectOffKeepsThePasscodeButStopsAutoPairing() throws {
        let (a, b) = makePair()
        func beaconProof() -> String? {
            a.engine.queue.sync {
                Beacon.parse(String(decoding: a.engine.currentBeacon(), as: UTF8.self), senderIP: "127.0.0.1")?.proof
            }
        }
        setPasscode(a, "shared")
        setPasscode(b, "shared")
        XCTAssertTrue(a.engine.queue.sync { a.engine.autoConnect }, "a first passcode turns Auto connect on")

        a.engine.setAutoConnect(false)
        XCTAssertNil(beaconProof())
        XCTAssertNil(a.engine.queue.sync { a.engine.handshakeContext().passphraseKey })
        XCTAssertNotNil(a.engine.queue.sync { a.engine.passphraseKey }, "the passcode is kept")
        wait("A shows Auto connect off, passcode kept") { !a.recorder.autoConnect && a.recorder.hasPassphrase }

        a.engine.enterForeground()
        b.engine.enterForeground()
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(a.engine.queue.sync { a.engine.trust.isTrusted(b.engine.ownId) })
        XCTAssertFalse(b.engine.queue.sync { b.engine.trust.isTrusted(a.engine.ownId) })

        a.engine.setAutoConnect(true)
        XCTAssertNotNil(beaconProof())
        wait("both connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
    }

    /// The first run of a build with Auto connect: on exactly when a passcode
    /// is stored, even one that can't be read right now; settled (saved) only
    /// when the store could tell.
    func testAutoConnectStartsOnOnlyWithAStoredPasscode() {
        func answer(_ keyRead: Bool, _ presence: SecretPresence) -> (Bool, Bool) {
            let result = SyncEngine.firstRunAutoConnect(keyRead: keyRead) { presence }
            return (result.on, result.settled)
        }
        XCTAssertTrue(answer(true, .unknown) == (true, true), "a passcode read now")
        XCTAssertTrue(answer(false, .present) == (true, true), "stored, unreadable now")
        XCTAssertTrue(answer(false, .absent) == (false, true), "no passcode")
        XCTAssertTrue(answer(false, .unknown) == (false, false), "can't tell: off for now, not saved")
    }

    /// A first run whose passcode can't be read saves no Auto connect answer,
    /// so a later start that can read it turns it on; the saved setting wins
    /// after that.
    func testAutoConnectFirstRunWithAnUnreadablePasscodeSavesNothing() throws {
        final class FlakySecrets: SecretStore {
            var readable = false
            let stored = Data(repeating: 7, count: 32)
            func data(for key: String) -> Data? { readable ? stored : nil }
            func set(_ data: Data?, for key: String) {}
            func presence(for key: String) -> SecretPresence { readable ? .present : .unknown }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cliplink-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let secrets = FlakySecrets()
        let identity = SoftwareIdentity()
        func savedSetting() -> Any? {
            let url = dir.appendingPathComponent("engine_settings.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["auto_connect"]
        }

        let first = SyncEngine(config: EngineConfig(storageDirectory: dir), identity: identity, secrets: secrets)
        XCTAssertFalse(first.queue.sync { first.autoConnect })
        first.setTailscaleIP("100.64.0.1")
        first.queue.sync {}
        XCTAssertNil(savedSetting(), "an unknown answer is never written, not even with other settings")
        first.shutdown()

        secrets.readable = true
        let second = SyncEngine(config: EngineConfig(storageDirectory: dir), identity: identity, secrets: secrets)
        XCTAssertTrue(second.queue.sync { second.autoConnect })
        XCTAssertEqual(savedSetting() as? Bool, true)
        second.shutdown()
    }

    /// Clearing the passcode turns Auto connect off; turning it on with no
    /// passcode does nothing.
    func testAutoConnectNeedsAPasscode() {
        let (a, _) = makePair()
        a.engine.setAutoConnect(true)
        XCTAssertFalse(a.engine.queue.sync { a.engine.autoConnect })
        setPasscode(a, "pw")
        a.engine.clearPassphrase()
        XCTAssertFalse(a.engine.queue.sync { a.engine.autoConnect })
    }

    func testHistoryCatchUpOnConnectAppliesOnlyNewest() throws {
        let (a, b) = makePair()
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        // A captures three things while nobody is around.
        a.engine.enterForeground()
        a.engine.sendText("first")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("second")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("third")
        wait("A has history") { a.recorder.items.count == 3 }

        b.engine.enterForeground()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        wait("B caught up") { b.recorder.items.count == 3 }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(b.recorder.receivedEntries.map(\.0.content), ["third"], "only the newest caught-up item lands on the clipboard")
        XCTAssertEqual(b.recorder.items.first?.entry.content, "third")
    }

    /// Drops `node`'s links and brings it back up, so each side sends its
    /// history_batch again.
    private func reconnect(_ node: Node, to other: Node) {
        let down = expectation(description: "backgrounded")
        node.engine.enterBackground(grace: 0) { down.fulfill() }
        wait(for: [down], timeout: 10)
        wait("link dropped") { other.recorder.connectedCount == 0 }
        node.engine.enterForeground()
        wait("reconnected", timeout: 30) { node.recorder.connectedCount == 1 && other.recorder.connectedCount == 1 }
    }

    /// Delete and Clear stick: the items go from a version 2 peer too (it is told),
    /// and what a later exchange of histories brings never includes them.
    func testDeletedAndClearedItemsGoFromBothDevicesAndDontComeBack() throws {
        let (a, b) = makePair()
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        a.engine.enterForeground()
        a.engine.sendText("keep")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("delete me")
        wait("A has history") { a.recorder.items.count == 2 }

        b.engine.enterForeground()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        wait("B caught up") { b.recorder.items.count == 2 }
        wait("B applied the newest") { b.recorder.receivedEntries.count == 1 }

        // Delete one on B: gone there, nothing new on B's clipboard - and A, a
        // version 2 peer, is told to delete it too.
        let doomed = try XCTUnwrap(b.recorder.items.first { $0.entry.content == "delete me" })
        b.engine.deleteItem(id: doomed.id)
        wait("B deleted it") { b.recorder.items.map(\.entry.content) == ["keep"] }
        XCTAssertTrue(DeletedStore(directory: b.dir).contains(doomed.entry), "tombstone persisted")
        wait("A deleted it too") { a.recorder.items.map(\.entry.content) == ["keep"] }
        XCTAssertTrue(DeletedStore(directory: a.dir).contains(doomed.entry), "and remembers it")
        XCTAssertEqual(b.recorder.receivedEntries.count, 1, "no delete ever touches the clipboard")
        XCTAssertEqual(a.recorder.receivedEntries.count, 0)

        // The heads of the next connection list what is left (and the deleted key);
        // "after delete" follows on the same link, so once it's here the heads
        // have been handled.
        reconnect(b, to: a)
        a.engine.sendText("after delete")
        wait("B got the new item") { b.recorder.items.contains { $0.entry.content == "after delete" } }
        XCTAssertEqual(b.recorder.items.map(\.entry.content), ["after delete", "keep"], "the deleted item stays deleted")
        XCTAssertFalse(b.recorder.receivedEntries.dropFirst().contains { $0.0.content == "delete me" }, "never re-applied")
        wait("A has the two left") { a.recorder.items.count == 2 }

        // Clear everything on B: A clears too. Then the same again.
        b.engine.clearHistory()
        wait("B cleared") { b.recorder.items.isEmpty }
        wait("A cleared") { a.recorder.items.isEmpty }
        reconnect(b, to: a)
        a.engine.sendText("after clear")
        wait("B got the newest item") { b.recorder.items.contains { $0.entry.content == "after clear" } }
        XCTAssertEqual(b.recorder.items.map(\.entry.content), ["after clear"], "nothing cleared came back")
        wait("A has only the new one") { a.recorder.items.count == 1 }
    }

    func testManualPairingNeedsAcceptOnBothSides() throws {
        let (a, b) = makePair()
        a.engine.setDeviceName("Alpha")
        b.engine.setDeviceName("Bravo")
        a.engine.enterForeground()
        b.engine.enterForeground()

        // A reaches B by address; B gets the same prompt from the inbound
        // handshake.
        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("both prompted") { a.recorder.pairingRequest != nil && b.recorder.pairingRequest != nil }
        XCTAssertEqual(a.recorder.pairingRequest?.deviceId, b.engine.ownId)
        XCTAssertEqual(b.recorder.pairingRequest?.deviceId, a.engine.ownId)
        XCTAssertEqual(a.recorder.pairingRequest?.name, "Bravo", "the prompt can name the peer (handshake DeviceName)")
        XCTAssertEqual(b.recorder.pairingRequest?.name, "Alpha")
        XCTAssertEqual(a.recorder.connectedCount, 0, "nothing flows before Accept")

        a.engine.acceptPairing()
        b.engine.acceptPairing()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        // Accept trusts it nameless; the name follows once the link decrypts
        // B's first line (its history batch).
        wait("stored with the trust record") { TrustStore(directory: a.dir).device(b.engine.ownId)?.name == "Bravo" }

        b.engine.sendText("paired!")
        wait("A received") { a.recorder.receivedEntries.contains { $0.0.content == "paired!" } }
    }

    func testDeviceNamesTravelInBeaconsAndHandshakes() throws {
        let (a, b) = makePair()
        a.engine.setSystemDeviceName("iPhone")
        b.engine.setDeviceName("  Colour's PC  ")
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        a.engine.enterForeground()
        b.engine.enterForeground()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }

        func name(_ node: Node, of other: Node) -> String? {
            node.recorder.devices.first { $0.deviceId == other.engine.ownId }?.name
        }
        wait("A shows B's name") { name(a, of: b) == "Colour's PC" }
        wait("B shows A's OS default name") { name(b, of: a) == "iPhone" }
        wait("A stored it") { TrustStore(directory: a.dir).device(b.engine.ownId)?.name == "Colour's PC" }
        wait("B stored it") { TrustStore(directory: b.dir).device(a.engine.ownId)?.name == "iPhone" }

        // A rename goes out in the very next beacon, but beacons are
        // unauthenticated: it's heard, yet a paired device keeps the name its
        // handshake stored - on screen and on disk - until the next handshake.
        func heard(_ node: Node, from other: Node) -> String? {
            node.engine.queue.sync { node.engine.sightings[other.engine.ownId]?.name }
        }
        func shownNow(_ node: Node, of other: Node) -> String? {
            node.engine.queue.sync { node.engine.buildSnapshot().devices.first(where: { $0.deviceId == other.engine.ownId })?.name }
        }
        b.engine.setDeviceName("Studio PC")
        a.engine.setDeviceName("Desk iPhone")
        wait("A heard B's rename") { heard(a, from: b) == "Studio PC" }
        wait("B heard A's rename") { heard(b, from: a) == "Desk iPhone" }
        XCTAssertEqual(shownNow(a, of: b), "Colour's PC", "a beacon never overrides a stored name")
        XCTAssertEqual(shownNow(b, of: a), "iPhone")
        XCTAssertEqual(TrustStore(directory: a.dir).device(b.engine.ownId)?.name, "Colour's PC", "nor is it stored")
        XCTAssertEqual(a.recorder.connectedCount, 1, "renames never drop the link")

        // The next handshake carries the new names, stored once the new link
        // decrypts its first line.
        reconnect(b, to: a)
        wait("A shows B's new name") { name(a, of: b) == "Studio PC" }
        wait("B shows A's new name") { name(b, of: a) == "Desk iPhone" }
        XCTAssertEqual(TrustStore(directory: a.dir).device(b.engine.ownId)?.name, "Studio PC")
        XCTAssertEqual(TrustStore(directory: b.dir).device(a.engine.ownId)?.name, "Desk iPhone")

        // A local nickname still wins; clearing the setting falls back to the OS name.
        a.engine.setNickname("My PC", for: b.engine.ownId)
        wait("nickname wins") { name(a, of: b) == "My PC" }
        a.engine.setDeviceName("")
        let beacon = a.engine.queue.sync { Beacon.parse(String(decoding: a.engine.currentBeacon(), as: UTF8.self), senderIP: "127.0.0.1") }
        XCTAssertEqual(beacon?.name, "iPhone")
    }

    /// Beacons are unauthenticated UDP: the name one carries is only ever
    /// shown - for a stranger, or a paired device with no stored name yet -
    /// never written to disk, and never shown over a name a handshake stored.
    func testBeaconNamesAreShownButNeverStored() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        let trustFile = a.dir.appendingPathComponent("trusted_devices.json")
        func hear(_ id: String, _ name: String?, proof: String? = nil) {
            let beacon = Beacon(tcpPort: 9, deviceId: id, proof: proof, address: nil, name: name, senderIP: "127.0.0.1")
            a.engine.queue.sync { a.engine.onBeacon(beacon) }
        }
        // The Devices row, then the label prompts, toasts and history use.
        func shown(_ id: String) -> [String?] {
            a.engine.queue.sync { () -> [String?] in
                let snapshot = a.engine.buildSnapshot()
                return [snapshot.devices.first(where: { $0.deviceId == id })?.name, snapshot.deviceNames[id]]
            }
        }
        func stored(_ id: String) -> String? { TrustStore(directory: a.dir).device(id)?.name }
        func stamp() -> Date? { (try? FileManager.default.attributesOfItem(atPath: trustFile.path))?[.modificationDate] as? Date }

        // A stranger nearby: shown by its beacon name, and nothing more.
        let stranger = SoftwareIdentity().publicKeyBase64
        hear(stranger, "Kitchen iPad")
        XCTAssertEqual(shown(stranger), ["Kitchen iPad", "Kitchen iPad"])
        XCTAssertNil(TrustStore(directory: a.dir).device(stranger))

        // Paired, with the name its handshake stored: beacons with that name
        // or another change nothing on screen or on disk.
        let desk = SoftwareIdentity().publicKeyBase64
        a.engine.queue.sync { a.engine.trust.trust(desk, address: "127.0.0.1", name: "Desk PC") }
        let before = try Data(contentsOf: trustFile)
        let written = stamp()
        for name in ["Desk PC", "Evil PC", "Desk PC", "Evil PC"] { hear(desk, name) }
        XCTAssertEqual(shown(desk), ["Desk PC", "Desk PC"], "a beacon never overrides a stored name")
        XCTAssertEqual(try Data(contentsOf: trustFile), before)
        XCTAssertEqual(stamp(), written, "no disk write for a beacon name")

        // Paired by its beacon's passcode proof, before any handshake: the
        // beacon's name is shown while none is stored, but isn't stored.
        let laptop = SoftwareIdentity().publicKeyBase64
        let proof = PassphraseAuth.proof(key: PassphraseAuth.deriveKey(passphrase: "pw"), deviceId: laptop)
        hear(laptop, "Travel Mac", proof: proof)
        XCTAssertTrue(a.engine.queue.sync { a.engine.trust.isTrusted(laptop) }, "auto-trusted by the proof")
        XCTAssertNil(stored(laptop), "nameless until a connection to it decrypts a line")
        XCTAssertEqual(shown(laptop), ["Travel Mac", "Travel Mac"])
        let paired = stamp()
        hear(laptop, "Other Mac", proof: proof)
        XCTAssertEqual(shown(laptop), ["Other Mac", "Other Mac"])
        XCTAssertNil(stored(laptop))
        XCTAssertEqual(stamp(), paired, "no disk write for a beacon name")
        XCTAssertEqual(stored(desk), "Desk PC")
    }

    /// The handshake signature covers only the ephemeral key, so a captured
    /// handshake from a paired device can be replayed with any DeviceName -
    /// but the replayer can never produce a line under the session key. The
    /// name is shown for that connection at once and stored only once the
    /// connection decrypts a line. Passcode pairing trusts it nameless.
    func testHandshakeNameIsStoredOnlyOnceTheLinkDecryptsALine() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        let peer = SoftwareIdentity()
        let peerId = peer.publicKeyBase64
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        func stored() -> String? { TrustStore(directory: a.dir).device(peerId)?.name }
        func shown() -> String? { a.engine.queue.sync { a.engine.buildSnapshot().deviceNames[peerId] } }
        func connect(as name: String) throws -> PeerLink {
            let link = try handshake(with: a, as: peer, named: name, passcode: passcode)
            // Registered, not "connected": the silent link below never sends a line.
            wait("A registered \(name)") { a.engine.queue.sync { a.engine.links.count == 1 } }
            return link
        }
        func hangUp(_ link: PeerLink) {
            link.close()
            wait("A dropped it") { a.engine.queue.sync { a.engine.links.isEmpty } }
        }

        // First contact, by passcode, on a link that never sends a line - all
        // a replayed handshake can do: trusted and shown by name, none stored.
        let silent = try connect(as: "Evil PC")
        XCTAssertTrue(TrustStore(directory: a.dir).isTrusted(peerId), "auto-paired by the passcode")
        XCTAssertEqual(shown(), "Evil PC", "shown for the connection at once")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNil(stored(), "never stored without a decrypted line")
        hangUp(silent)
        XCTAssertNil(stored())
        XCTAssertNil(shown(), "nor shown once that connection is gone")

        // The real device: its first line (the history batch every peer sends
        // at once) proves it holds the session key, and the name is stored.
        let real = try connect(as: "Desk PC")
        real.goLive()
        real.send(Envelope(type: Wire.MessageType.historyBatch, payload: "[]").jsonString())
        wait("stored once the link decrypted a line") { stored() == "Desk PC" }
        XCTAssertEqual(shown(), "Desk PC")
        hangUp(real)

        // A replay against the stored name: never shown over it, never stored.
        let replayed = try connect(as: "Evil PC")
        XCTAssertEqual(shown(), "Desk PC", "a stored name wins over an unproven one")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(stored(), "Desk PC")
        hangUp(replayed)
    }

    /// One key covers both directions, so a replayer that can't make a line
    /// can still send A's own lines back: the history batch at once, then
    /// every ping. An echo proves nothing - A drops the link at the first
    /// one, stores and keeps no name from it, and a working link to the same
    /// device stays.
    func testEchoedLinesNeverProveAReplayedHandshake() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        let peer = SoftwareIdentity()
        let peerId = peer.publicKeyBase64
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        func stored() -> String? { TrustStore(directory: a.dir).device(peerId)?.name }
        func shown() -> String? { a.engine.queue.sync { a.engine.buildSnapshot().deviceNames[peerId] } }
        func heard() -> String? { a.engine.queue.sync { a.engine.sightings[peerId]?.name } }
        func live() -> PeerLink? { a.engine.queue.sync { a.engine.links[peerId] } }
        /// A handshake line `peer` really sent, as a replayer holds it: the
        /// ephemeral key's private half long gone, the name edited.
        func replay(as name: String) throws -> Reflector {
            let ephemeral = P256.KeyAgreement.PrivateKey().publicKey.derRepresentation
            let signature = try peer.sign(ephemeral)
            let line = HandshakeMessage(
                ephemeralPublicKey: ephemeral.base64EncodedString(),
                identityPublicKey: peerId,
                signature: signature.base64EncodedString(),
                passphraseProof: PassphraseAuth.proof(key: passcode, deviceId: peerId),
                deviceName: name
            ).jsonString()
            return Reflector(port: a.engine.config.listenPort, handshake: line)
        }

        // First contact, trusted by the passcode proof the line carries.
        let first = try replay(as: "Evil PC")
        wait("A dropped the echoing link") { first.closed }
        wait("A let its name go") { heard() == nil }
        XCTAssertGreaterThan(first.echoed, 0, "dropped for an echo")
        XCTAssertNil(live())
        XCTAssertNil(stored(), "an echo proves nothing")
        XCTAssertNil(shown())
        first.close()

        // The real device: A decrypts its first line, stores its name, and
        // has a working link to it.
        let real = try handshake(with: a, as: peer, named: "Desk PC", passcode: passcode)
        real.goLive()
        real.send(Envelope(type: Wire.MessageType.historyBatch, payload: "[]").jsonString())
        wait("stored once the link decrypted a line") { stored() == "Desk PC" }
        let working = try XCTUnwrap(live())
        XCTAssertTrue(working.hasReceivedSessionLine)

        // A replay while it's up: dropped at its first echo, and the working
        // link is never replaced.
        let second = try replay(as: "Evil PC")
        wait("A dropped the echoing link") { second.closed }
        wait("A let its name go") { heard() == nil }
        XCTAssertGreaterThan(second.echoed, 0, "dropped for an echo")
        XCTAssertTrue(live() === working, "the working link stays")
        XCTAssertFalse(real.isClosed)
        XCTAssertEqual(stored(), "Desk PC")
        XCTAssertEqual(shown(), "Desk PC")
        second.close()
        real.close()
    }

    /// Completes a handshake with `node` as `peer`, calling itself `name`. This
    /// side of the link stays held - it sends nothing - until it goes live.
    /// `protocolVersion`: the sync version it announces (none by default: a build
    /// from before version 2). `caps`: the handshake's Caps (none by default).
    private func handshake(with node: Node, as peer: SoftwareIdentity, named name: String, passcode: Data, protocolVersion: Int? = nil, caps: [String] = []) throws -> PeerLink {
        let context = HandshakeContext(identity: peer, trusted: [node.engine.ownId], passphraseKey: passcode, deviceName: name, protocolVersion: protocolVersion, caps: caps)
        let done = expectation(description: "handshake as \(name)")
        var link: PeerLink?
        PeerLink.dial(host: "127.0.0.1", port: node.engine.config.listenPort, context: context, connectTimeout: 3,
                      maxLineBytes: 1 << 20, deliveryQueue: .main, gate: { _ in true }) { result in
            if case .success(let l) = result { link = l } else { XCTFail("handshake as \(name): \(result)") }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return try XCTUnwrap(link)
    }

    /// With requests switched off (what the Share extension runs with) an
    /// untrusted device is refused outright unless a passcode matches - the
    /// behaviour every platform had before pairing requests could arrive out
    /// of the blue.
    func testUntrustedPeerIsRefusedWhenRequestsAreOff() throws {
        let (a, b) = makePair(configureB: { $0.acceptPairingRequests = false })
        a.engine.enterForeground()
        b.engine.enterForeground()
        XCTAssertEqual(reach(a, b), .refused("127.0.0.1"))
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)
        XCTAssertEqual(b.recorder.connectedCount, 0)
    }

    // MARK: - Pairing requests out of the blue, ignoring, blocking

    /// `a` reaches `b` by address, however `b` is set up. The outcome is what
    /// `a`'s user is told.
    private func reach(_ a: Node, _ b: Node) -> PairOutcome {
        let done = expectation(description: "pair outcome")
        var result: PairOutcome?
        a.engine.pair(with: "127.0.0.1:\(b.engine.config.listenPort)") { outcome in
            result = outcome
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result ?? .empty
    }

    /// A stranger asks `node` to pair - the link stays held on the stranger's
    /// side too.
    private func ask(_ node: Node, as stranger: SoftwareIdentity = SoftwareIdentity(), named name: String = "Stranger") throws -> PeerLink {
        let context = HandshakeContext(identity: stranger, trusted: [], passphraseKey: nil, deviceName: name)
        let done = expectation(description: "ask as \(name)")
        var link: PeerLink?
        PeerLink.dial(host: "127.0.0.1", port: node.engine.config.listenPort, context: context, connectTimeout: 3,
                      maxLineBytes: 1 << 20, deliveryQueue: .main, gate: { _ in true }) { result in
            if case .success(let l) = result { link = l }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return try XCTUnwrap(link, "the handshake as \(name) should complete")
    }

    func testStrangerCanAskToPairAtAnyTime() throws {
        let (a, b) = makePair()
        a.engine.enterForeground()
        b.engine.enterForeground()

        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("b is asked") { b.recorder.pairingRequests.count == 1 }
        let request = try XCTUnwrap(b.recorder.pairingRequests.first)
        XCTAssertEqual(request.deviceId, a.engine.ownId)
        XCTAssertFalse(request.initiatedByUs, "it came to b out of the blue")
        XCTAssertEqual(request.address, "127.0.0.1")
        XCTAssertEqual(b.recorder.connectedCount, 0, "held: nothing flows before the user decides")
        wait("a holds b as its own request") { a.recorder.pairingRequests.count == 1 }
        XCTAssertTrue(a.recorder.pairingRequests[0].initiatedByUs, "a reached out, so its user expects the prompt")

        b.engine.acceptPairing(deviceId: a.engine.ownId)
        a.engine.acceptPairing(deviceId: b.engine.ownId)
        wait("paired") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)
        a.engine.sendText("hello after the request")
        wait("synced") { b.recorder.receivedEntries.contains { $0.0.content == "hello after the request" } }
    }

    /// Windows, Android and HarmonyOS hold the FIRST candidate and turn later
    /// ones away; holding the newest here would leave the two ends with
    /// different sockets, both of which then die.
    func testSecondRequestFromTheSameDeviceIsTurnedAway() throws {
        let (_, b) = makePair()
        b.engine.enterForeground()
        let who = SoftwareIdentity()
        let first = try ask(b, as: who)
        wait("one request") { b.recorder.pairingRequests.count == 1 }
        let second = try ask(b, as: who)
        wait("the later connection was closed") { second.isClosed }
        XCTAssertFalse(first.isClosed, "the first one stands")
        XCTAssertEqual(b.recorder.pairingRequests.count, 1)
        first.close()
        wait("withdrawn when its link closes") { b.recorder.pairingRequests.isEmpty }
    }

    func testSeveralDevicesQueueUpOldestFirstAndTheLimitHolds() throws {
        let (_, b) = makePair()
        b.engine.enterForeground()
        let ids = (0..<4).map { _ in SoftwareIdentity() }
        var links: [PeerLink] = []
        for (i, id) in ids.enumerated() {
            links.append(try ask(b, as: id, named: "Phone \(i)"))
            if i < 3 { wait("request \(i + 1) queued") { b.recorder.pairingRequests.count == i + 1 } }
        }
        wait("the fourth was dropped") { links[3].isClosed }
        XCTAssertEqual(b.recorder.pairingRequests.map(\.deviceId), ids.prefix(3).map(\.publicKeyBase64), "oldest first, capped at three")
        XCTAssertEqual(b.recorder.pairingRequests.first?.name, "Phone 0")

        b.engine.acceptPairing()   // the oldest
        // Registered, not "connected": the test's raw link sends no line.
        wait("accepted the first") { b.engine.queue.sync { b.engine.links.count == 1 } }
        wait("the other two still wait") { b.recorder.pairingRequests.map(\.deviceId) == ids[1..<3].map(\.publicKeyBase64) }
        XCTAssertEqual(b.recorder.pairingRequests.map(\.deviceId), ids[1..<3].map(\.publicKeyBase64))
        links.forEach { $0.close() }
    }

    /// Ignoring a request is not a block: the device is only held back for the
    /// quiet time (the next test lifts it).
    func testIgnoringIsNotBlockingButHoldsTheDeviceBack() throws {
        let (a, b) = makePair()
        a.engine.enterForeground()
        b.engine.enterForeground()
        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("b is asked") { b.recorder.pairingRequests.count == 1 }

        b.engine.ignorePairing(deviceId: a.engine.ownId)
        wait("request gone") { b.recorder.pairingRequests.isEmpty }
        XCTAssertNotEqual(b.recorder.device(a.engine.ownId)?.blocked, true, "ignoring is not blocking")

        wait("a let go of its side") { a.recorder.pairingRequests.isEmpty }
        _ = reach(a, b)
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty, "held back: it was ignored a moment ago")
    }

    /// Ignoring a request keeps that device quiet for a while; the pairing
    /// screen opening ends it for everyone (`liftRequestQuiet`).
    func testLiftingRequestQuietLetsAnIgnoredDeviceAskAgain() throws {
        let (a, b) = makePair()
        a.engine.enterForeground()
        b.engine.enterForeground()
        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("b is asked") { b.recorder.pairingRequests.count == 1 }
        b.engine.ignorePairing(deviceId: a.engine.ownId)
        wait("request gone") { b.recorder.pairingRequests.isEmpty }
        wait("a let go of its side") { a.recorder.pairingRequests.isEmpty }

        _ = reach(a, b)
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty, "held back: it was ignored a moment ago")

        b.engine.liftRequestQuiet()
        wait("a let go of its side again") { a.recorder.pairingRequests.isEmpty }
        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("asked again") { b.recorder.pairingRequests.count == 1 }
    }

    /// Hearing a stranger's beacon is no reason to dial it: nothing is asked or
    /// connected until someone pairs on purpose (a code, an address, Trust) -
    /// not even for a beacon that still says "pairing open", as older builds
    /// send.
    func testAStrangersBeaconIsNeverDialled() throws {
        let (a, b) = makePair()
        a.engine.enterForeground()
        b.engine.enterForeground()
        wait("each hears the other") {
            a.recorder.device(b.engine.ownId)?.nearby == true && b.recorder.device(a.engine.ownId)?.nearby == true
        }
        for (me, other) in [(a, b), (b, a)] {
            let older = "\(other.engine.config.listenPort):\(other.engine.ownId):-:-:1"
            me.engine.queue.sync { me.engine.handleDatagram(Data(older.utf8), from: "127.0.0.1") }
        }
        // Beacons come every 2 s: leave a few rounds for a dial that never happens.
        RunLoop.main.run(until: Date().addingTimeInterval(7))
        XCTAssertTrue(a.recorder.pairingRequests.isEmpty)
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)
        XCTAssertEqual(a.recorder.connectedCount, 0)
        XCTAssertEqual(b.recorder.connectedCount, 0)
    }

    func testAFloodOfRequestsIsDroppedWithoutPrompts() throws {
        let (_, b) = makePair(configureB: { $0.requestBudget = 2 })
        b.engine.enterForeground()
        let one = try ask(b, as: SoftwareIdentity())
        wait("first queued") { b.recorder.pairingRequests.count == 1 }
        let two = try ask(b, as: SoftwareIdentity())
        wait("second queued") { b.recorder.pairingRequests.count == 2 }
        let three = try ask(b, as: SoftwareIdentity())
        wait("the third was dropped") { three.isClosed }
        XCTAssertEqual(b.recorder.pairingRequests.count, 2, "over budget: no prompt for the third")
        [one, two, three].forEach { $0.close() }
    }

    func testShareExtensionStyleEngineNeverAcceptsRequests() throws {
        let (_, b) = makePair(configureB: { $0.acceptPairingRequests = false })
        b.engine.enterForeground()
        let link = try? ask(b)
        wait("refused or closed") { link == nil || link?.isClosed == true }
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)
    }

    func testBlockedDeviceIsNeverTrustedDialledOrAskedAboutEvenWithTheSamePasscode() throws {
        let (a, b) = makePair()
        setPasscode(a, "shared passcode 123")
        setPasscode(b, "shared passcode 123")
        a.engine.enterForeground()
        b.engine.enterForeground()
        wait("auto-paired first") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }

        // Blocking closes the link, untrusts it, and refuses everything after.
        b.engine.blockDevice(a.engine.ownId)
        wait("link closed") { b.recorder.connectedCount == 0 && a.recorder.connectedCount == 0 }
        let row = try XCTUnwrap(b.recorder.device(a.engine.ownId), "a blocked device keeps a card")
        XCTAssertTrue(row.blocked)
        XCTAssertFalse(row.trusted)
        RunLoop.main.run(until: Date().addingTimeInterval(6))   // beacons every 2 s
        XCTAssertEqual(b.recorder.connectedCount, 0, "a matching passcode does not get past a block")
        XCTAssertEqual(a.recorder.connectedCount, 0)
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty, "and it never prompts")
        // Even a fresh handshake as the blocked device is cut off at once.
        let again = try? ask(b, as: try XCTUnwrap(a.engine.identity as? SoftwareIdentity), named: "a again")
        wait("cut off") { again == nil || again?.isClosed == true }
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)
    }

    func testUnblockLetsItTalkAgainButDoesNotTrustIt() throws {
        let (a, b) = makePair()
        b.engine.blockDevice(a.engine.ownId)
        a.engine.enterForeground()
        b.engine.enterForeground()
        wait("listed as blocked") { b.recorder.device(a.engine.ownId)?.blocked == true }
        XCTAssertEqual(reach(a, b), .refused("127.0.0.1"))
        XCTAssertTrue(b.recorder.pairingRequests.isEmpty)

        b.engine.unblockDevice(a.engine.ownId)
        wait("unblocked") { b.recorder.device(a.engine.ownId)?.blocked != true }
        XCTAssertEqual(b.recorder.device(a.engine.ownId)?.trusted ?? false, false, "unblocking never trusts")
        XCTAssertEqual(reach(a, b), .prompt("127.0.0.1"))
        wait("it can ask again") { b.recorder.pairingRequests.count == 1 }
    }

    func testScanningABlockedDevicesCodeSaysSo() throws {
        let (a, b) = makePair()
        a.engine.enterForeground()
        a.engine.blockDevice(b.engine.ownId)
        let done = expectation(description: "outcome")
        var result: PairOutcome?
        a.engine.pair(with: PairingInfo(publicKey: b.engine.ownId, address: "127.0.0.1", name: "Desk PC").jsonString()) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(result, .blocked(name: "Desk PC"))
    }

    func testBlocksSurviveARestart() throws {
        let (a, b) = makePair()
        b.engine.blockDevice(a.engine.ownId)
        wait("blocked") { b.recorder.device(a.engine.ownId)?.blocked == true }
        b.engine.shutdown()
        let again = SyncEngine(config: b.engine.config, identity: b.engine.identity, secrets: b.engine.secrets)
        let recorder = Recorder()
        again.delegate = recorder
        again.enterForeground()
        wait("still blocked after a restart") { recorder.device(a.engine.ownId)?.blocked == true }
        again.shutdown()
    }

    /// A handshake in this device's own identity is never a peer - our line
    /// sent back, or our own listener dialled - and two of our own
    /// connections wired together would each take the other's lines as
    /// proof. Refused both ways, even with our own passcode proof on the
    /// line; nothing ever trusts our own id.
    func testOwnIdentityIsRefusedBothWaysAndNeverTrusted() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }
        let own = a.engine.ownId
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        func untouched(_ step: String) {
            a.engine.queue.sync {
                XCTAssertTrue(a.engine.links.isEmpty, step)
                XCTAssertNil(a.engine.pending, step)
                XCTAssertFalse(a.engine.trust.isTrusted(own), step)
                XCTAssertNil(a.engine.sightings[own], step)
            }
            XCTAssertFalse(TrustStore(directory: a.dir).isTrusted(own), step)
            XCTAssertNil(a.recorder.pairingRequest, step)
        }

        // Inbound: our own identity, a valid signature, our passcode proof.
        let ephemeral = P256.KeyAgreement.PrivateKey().publicKey.derRepresentation
        let signature = try a.engine.identity.sign(ephemeral)
        let line = HandshakeMessage(
            ephemeralPublicKey: ephemeral.base64EncodedString(),
            identityPublicKey: own,
            signature: signature.base64EncodedString(),
            passphraseProof: PassphraseAuth.proof(key: passcode, deviceId: own),
            deviceName: "Me Again"
        ).jsonString()
        let inbound = Reflector(port: a.engine.config.listenPort, handshake: line)
        wait("A hung up on it") { inbound.closed }
        XCTAssertEqual(inbound.echoed, 0, "not one session line")
        inbound.close()
        untouched("inbound")

        // Outbound: A dials its own listener, which answers as A.
        let outcome = expectation(description: "pair outcome")
        var result: PairOutcome?
        a.engine.pair(with: "127.0.0.1:\(a.engine.config.listenPort)") { o in
            result = o
            outcome.fulfill()
        }
        wait(for: [outcome], timeout: 15)
        if case .ownCode = result {} else { XCTFail("expected ownCode, got \(String(describing: result))") }
        Thread.sleep(forTimeInterval: 0.5)
        untouched("outbound")

        // Nor any other way: our own beacon replayed with our proof, or the
        // Devices tab's Trust.
        let beacon = Beacon(tcpPort: Int(a.engine.config.listenPort), deviceId: own, proof: PassphraseAuth.proof(key: passcode, deviceId: own),
                            address: nil, name: "Me Again", senderIP: "127.0.0.1")
        a.engine.queue.sync { a.engine.onBeacon(beacon) }
        a.engine.trustDevice(own)
        untouched("beacon and trust")
    }

    /// The same for a copy of our id spelt another way - re-wrapped, without
    /// its padding, padding bits set - which still names our key: refused by
    /// the key, not the text, even with a passcode proof made for that
    /// spelling.
    func testRespeltOwnIdentityIsRefusedToo() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }
        let own = a.engine.ownId
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        func untouched(_ step: String) {
            a.engine.queue.sync {
                XCTAssertTrue(a.engine.links.isEmpty, step)
                XCTAssertNil(a.engine.pending, step)
                XCTAssertTrue(a.engine.trust.all.isEmpty, step)
                XCTAssertTrue(a.engine.sightings.isEmpty, step)
            }
            XCTAssertTrue(TrustStore(directory: a.dir).all.isEmpty, step)
            XCTAssertNil(a.recorder.pairingRequest, step)
        }

        let copies = [own.replacingOccurrences(of: "A", with: "A "), String(own.dropLast(2)), own + "\r\n", Self.withSpareBitSet(own)]
        for copy in copies {
            let step = copy.debugDescription
            XCTAssertNotEqual(copy, own)
            XCTAssertTrue(a.engine.isOwnIdentity(copy), step)

            // Inbound: our key under that spelling, a valid signature, and
            // the passcode proof for that spelling.
            let ephemeral = P256.KeyAgreement.PrivateKey().publicKey.derRepresentation
            let signature = try a.engine.identity.sign(ephemeral)
            let line = HandshakeMessage(
                ephemeralPublicKey: ephemeral.base64EncodedString(),
                identityPublicKey: copy,
                signature: signature.base64EncodedString(),
                passphraseProof: PassphraseAuth.proof(key: passcode, deviceId: copy),
                deviceName: "Me Again"
            ).jsonString()
            let inbound = Reflector(port: a.engine.config.listenPort, handshake: line)
            wait("A hung up on \(step)") { inbound.closed }
            XCTAssertEqual(inbound.echoed, 0, "not one session line")
            inbound.close()
            untouched("handshake as \(step)")

            // Nor as a beacon with that proof, a pairing code, or Trust.
            let beacon = Beacon(tcpPort: Int(a.engine.config.listenPort), deviceId: copy, proof: PassphraseAuth.proof(key: passcode, deviceId: copy),
                                address: nil, name: "Me Again", senderIP: "127.0.0.1")
            a.engine.queue.sync { a.engine.onBeacon(beacon) }
            a.engine.trustDevice(copy)
            let outcome = expectation(description: "pair outcome")
            var result: PairOutcome?
            a.engine.pair(with: PairingInfo(publicKey: copy, address: nil).jsonString()) { o in
                result = o
                outcome.fulfill()
            }
            wait(for: [outcome], timeout: 10)
            XCTAssertEqual(result, .ownCode, step)
            untouched("beacon, code and trust as \(step)")
        }
    }

    /// `id` with a spare bit set in its last digit (91 bytes leave 4 bits
    /// over): our key all the same to a decoder that ignores them.
    private static func withSpareBitSet(_ id: String) -> String {
        let digits = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        var chars = Array(id)
        let last = chars.count - 3 // before the "=="
        guard let value = digits.firstIndex(of: chars[last]) else { return id }
        chars[last] = digits[value | 0x01]
        return String(chars)
    }

    /// The handshake itself turns our own key away however it is spelt, as
    /// the dialer and as the acceptor: "that's this device", before trust or
    /// a passcode count. Compared as text, a spelling this decoder rejects
    /// would end as a bad signature instead (a pairing dial says "refused",
    /// not "your own code"), and one it takes would connect us to ourselves.
    /// Anyone else's key gets through.
    func testHandshakeRefusesOurOwnKeyHoweverItIsSpelt() throws {
        let me = SoftwareIdentity()
        let own = me.publicKeyBase64
        let spellings = [own.replacingOccurrences(of: "A", with: "A "), String(own.dropLast(2)), own + "\r\n", Self.withSpareBitSet(own)]
        func context(_ identity: IdentitySigner) -> HandshakeContext {
            HandshakeContext(identity: identity, trusted: [], passphraseKey: nil, deviceName: nil, acceptRequests: true)
        }
        let port = Self.portBase
        Self.portBase += 10

        // Two listeners: one answering as `answerAs`, for us to dial; one
        // answering as us, for a raw socket to dial.
        var answerAs: IdentitySigner = me
        var answered: [PeerLink] = []
        var accepted: [Result<PeerLink, HandshakeFailure>] = []
        var ready = 0
        let dialled = try TCPServer(port: port)
        let listening = try TCPServer(port: port + 1)
        defer {
            dialled.stop()
            listening.stop()
        }
        dialled.onConnection = { connection in
            DispatchQueue.main.async {
                PeerLink.accept(connection: connection, context: context(answerAs), maxLineBytes: 1 << 20, deliveryQueue: .main) { result in
                    if case .success(let link) = result { answered.append(link) }
                }
            }
        }
        listening.onConnection = { connection in
            DispatchQueue.main.async {
                PeerLink.accept(connection: connection, context: context(me), maxLineBytes: 1 << 20, deliveryQueue: .main) { accepted.append($0) }
            }
        }
        for server in [dialled, listening] {
            server.onState = { up, _ in DispatchQueue.main.async { if up { ready += 1 } } }
            server.start()
        }
        wait("both listening") { ready == 2 }

        // We dial, and the far end answers in our key.
        func dial(answeredAs identity: IdentitySigner) -> Result<PeerLink, HandshakeFailure>? {
            answerAs = identity
            let done = expectation(description: "dial")
            var outcome: Result<PeerLink, HandshakeFailure>?
            PeerLink.dial(host: "127.0.0.1", port: port, context: context(me), connectTimeout: 3,
                          maxLineBytes: 1 << 20, deliveryQueue: .main, gate: { _ in true }) { result in
                outcome = result
                done.fulfill()
            }
            wait(for: [done], timeout: 15)
            return outcome
        }
        for spelling in spellings {
            XCTAssertNotEqual(spelling, own)
            let outcome = dial(answeredAs: RespeltIdentity(me, as: spelling))
            if case .failure(.selfConnection) = outcome {} else { XCTFail("dialled \(spelling.debugDescription): \(String(describing: outcome))") }
        }
        let other = dial(answeredAs: SoftwareIdentity())
        if case .success(let link) = other { link.close() } else { XCTFail("dialled another key: \(String(describing: other))") }

        // They dial us, in our key, with a valid signature.
        func dialledIn(as spelling: String, signedBy identity: IdentitySigner) throws -> Result<PeerLink, HandshakeFailure>? {
            let ephemeral = P256.KeyAgreement.PrivateKey().publicKey.derRepresentation
            let signature = try identity.sign(ephemeral)
            let line = HandshakeMessage(
                ephemeralPublicKey: ephemeral.base64EncodedString(),
                identityPublicKey: spelling,
                signature: signature.base64EncodedString(),
                passphraseProof: nil
            ).jsonString()
            let before = accepted.count
            let inbound = Reflector(port: port + 1, handshake: line)
            defer { inbound.close() }
            wait("handshake as \(spelling.debugDescription) settled") { accepted.count > before }
            return accepted.last
        }
        for spelling in spellings {
            let outcome = try dialledIn(as: spelling, signedBy: me)
            if case .failure(.selfConnection) = outcome {} else { XCTFail("accepted \(spelling.debugDescription): \(String(describing: outcome))") }
        }
        let stranger = SoftwareIdentity()
        let welcome = try dialledIn(as: stranger.publicKeyBase64, signedBy: stranger)
        if case .success(let link) = welcome { link.close() } else { XCTFail("accepted another key: \(String(describing: welcome))") }
        answered.forEach { $0.close() }
    }

    func testBackgroundRefreshCatchesUpThenTearsDown() throws {
        let (a, b) = makePair()
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        a.engine.enterForeground()
        a.engine.sendText("copied on the PC while the phone was asleep")
        wait("A has it") { a.recorder.items.count == 1 }

        let done = expectation(description: "background round")
        var got: [ClipboardEntry] = []
        b.engine.runBackgroundSync(budget: 20) { entries in
            got = entries
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(got.map(\.content), ["copied on the PC while the phone was asleep"])
        XCTAssertEqual(b.recorder.items.count, 1)
        wait("B tore down") { !b.recorder.running && a.recorder.connectedCount == 0 }
    }

    /// The Share extension is a second process running its own engine over
    /// the SAME storage and identity as the app (App Group + shared Keychain).
    func testShareExtensionItemReachesAppHistoryAndLatePeers() throws {
        let (app, peer) = makePair()
        setPasscode(app, "pw")
        setPasscode(peer, "pw")
        app.engine.enterForeground()
        // App goes to the background (its sockets close) ...
        let backgrounded = expectation(description: "backgrounded")
        app.engine.enterBackground(grace: 0) { backgrounded.fulfill() }
        wait(for: [backgrounded], timeout: 10)

        // ... and the user shares something: the extension's own engine.
        var extConfig = app.engine.config
        extConfig.logSink = nil
        let ext = SyncEngine(config: extConfig, identity: app.engine.identity, secrets: app.engine.secrets)
        let extRecorder = Recorder()
        ext.delegate = extRecorder
        ext.enterForeground()
        let sent = expectation(description: "shared")
        ext.sendText("shared from Safari") { _ in sent.fulfill() }
        wait(for: [sent], timeout: 10)
        let finished = expectation(description: "extension finished")
        ext.finish(grace: 2) { finished.fulfill() }
        wait(for: [finished], timeout: 10)

        // Back in the app: the shared item is in its history ...
        app.engine.enterForeground()
        wait("app sees the shared item") { app.recorder.items.contains { $0.entry.content == "shared from Safari" } }
        XCTAssertEqual(app.recorder.items.first { $0.entry.content == "shared from Safari" }?.isOwn, true)

        // ... and a peer that only shows up now still gets it (history_batch).
        peer.engine.enterForeground()
        wait("peer got it") { peer.recorder.items.contains { $0.entry.content == "shared from Safari" } }
    }

    /// App live (iPad side by side) + Share extension: the extension doesn't
    /// start a second node; it stores the item and pings, and the app's live
    /// node sends it straight away.
    func testShareExtensionHandsOffToLiveApp() throws {
        let (app, peer) = makePair()
        setPasscode(app, "pw")
        setPasscode(peer, "pw")
        app.engine.enterForeground()
        peer.engine.enterForeground()
        wait("connected") { app.recorder.connectedCount == 1 && peer.recorder.connectedCount == 1 }

        let ext = SyncEngine(config: app.engine.config, identity: app.engine.identity, secrets: app.engine.secrets)
        let stored = expectation(description: "stored")
        ext.sendText("shared while the app is open") { _ in stored.fulfill() }
        wait(for: [stored], timeout: 10)
        SyncEngine.announceExternalChange()

        wait("peer got it live") { peer.recorder.receivedEntries.contains { $0.0.content == "shared while the app is open" } }
        wait("app lists it") { app.recorder.items.contains { $0.entry.content == "shared while the app is open" } }
        ext.shutdown()
    }

    /// The Share extension's node drops file bytes, so it must never ask for
    /// any - not even the blobs missing from the history it shares with the
    /// app: the peer would stream each whole file for nothing.
    func testShareExtensionNeverAsksForFileBytes() throws {
        let (app, peer) = makePair()
        setPasscode(app, "pw")
        setPasscode(peer, "pw")
        app.engine.enterForeground()
        peer.engine.enterForeground()
        wait("connected") { app.recorder.connectedCount == 1 && peer.recorder.connectedCount == 1 }

        // The app has the peer's file in its history but not its bytes (as
        // after a download cut short).
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).bin")
        try Data(repeating: 7, count: 4096).write(to: source)
        peer.engine.sendFile(at: source, name: "notes.bin", moveIntoStore: false)
        wait("app got the file") { app.recorder.receivedEntries.contains { $0.0.type == "file" && $0.1 != nil } }
        let entry = try XCTUnwrap(app.recorder.receivedEntries.first { $0.0.type == "file" }?.0)
        let payload = try XCTUnwrap(FilePayload.parse(entry.content))
        let backgrounded = expectation(description: "backgrounded")
        app.engine.enterBackground(grace: 0) { backgrounded.fulfill() }
        wait(for: [backgrounded], timeout: 10)
        app.engine.files.delete(payload.fileHash)

        var extConfig = app.engine.config
        extConfig.sendOnly = true
        let ext = SyncEngine(config: extConfig, identity: app.engine.identity, secrets: app.engine.secrets)
        let extRecorder = Recorder()
        ext.delegate = extRecorder
        ext.enterForeground()
        // A new link asks for missing blobs as it registers, before it counts
        // as connected.
        wait("extension connected", timeout: 30) { extRecorder.connectedCount == 1 }
        XCTAssertTrue(ext.queue.sync { ext.requestedAt.isEmpty }, "no file_request from a sender only")
        XCTAssertFalse(ext.files.exists(payload.fileHash))
        ext.shutdown()
    }

    /// An empty file has no bytes to stream, and needs none: sent, it is a
    /// well-formed entry (size 0, the hash of nothing); received - either
    /// spelling of the hash - it is written here at once, and never asked
    /// for, whether it arrives live or a new link finds its blob missing.
    /// Any other file with no bytes here is still asked for.
    func testEmptyFilesAreWrittenHereNeverRequested() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }
        let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        XCTAssertEqual(SyncEngine.emptyFileKey, empty)
        func dropBlob() { a.engine.queue.sync { a.engine.files.delete(empty) } }

        // Sent from here (the app and the Share extension both come this way).
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString).txt")
        try Data().write(to: source)
        let sent = expectation(description: "empty file sent")
        a.engine.sendFile(at: source, name: "empty.txt", moveIntoStore: false) { result in
            if case .sent = result { sent.fulfill() } else { XCTFail("\(result)") }
        }
        wait(for: [sent], timeout: 10)
        wait("A lists it") { a.recorder.items.contains { $0.kind == .file } }
        let mine = try XCTUnwrap(a.recorder.items.first { $0.kind == .file })
        XCTAssertEqual(mine.filePayload, FilePayload(fileName: "empty.txt", fileHash: empty.uppercased(), fileSize: 0))
        XCTAssertNotNil(EntrySigning.verified(mine.entry))
        XCTAssertTrue(mine.fileAvailable)

        // A peer, watching for A's file_requests on its link.
        let peer = SoftwareIdentity()
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        var requested: [String] = []
        func connect() throws -> PeerLink {
            let link = try handshake(with: a, as: peer, named: "Peer", passcode: passcode)
            link.onMessage = { _, text in
                guard let envelope = Envelope.parse(text), envelope.type == Wire.MessageType.fileRequest,
                      let request = FileRequestMessage.parse(envelope.payload) else { return }
                requested.append(FileStore.key(request.fileHash))
            }
            // Registered, not "connected": a bare test peer sends no line, and the
            // connected count waits for one.
            wait("A registered the peer") { a.engine.queue.sync { a.engine.links.count == 1 } }
            link.goLive()
            return link
        }
        func send(_ payload: FilePayload, on link: PeerLink) throws -> ClipboardEntry {
            let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer)
            link.send(Envelope(type: Wire.MessageType.entry, payload: entry.jsonString()).jsonString())
            return entry
        }
        func receivedEmpty(_ entry: ClipboardEntry) -> Bool {
            guard let url = a.recorder.receivedEntries.first(where: { $0.0.signature == entry.signature })?.1 else { return false }
            return (try? Data(contentsOf: url))?.isEmpty == true
        }

        // A's own entry is missing its blob when the link comes up: written
        // again, not asked for.
        dropBlob()
        let link = try connect()
        wait("A wrote its own empty file again") { a.engine.files.exists(empty) }

        // The peer's entries, Android's lowercase and Windows' uppercase.
        dropBlob()
        let lower = try send(FilePayload(fileName: "blank.log", fileHash: empty, fileSize: 0), on: link)
        wait("A has the lowercase one") { receivedEmpty(lower) }
        dropBlob()
        let upper = try send(FilePayload(fileName: "BLANK.LOG", fileHash: empty.uppercased(), fileSize: 0), on: link)
        wait("A has the uppercase one") { receivedEmpty(upper) }

        // Size 0 with any other hash is no empty file: asked for. Lines on
        // one link arrive in order, so any request for the empty one is in.
        let other = ContentHash.sha256Hex(Data("not empty".utf8))
        _ = try send(FilePayload(fileName: "claims-empty.bin", fileHash: other, fileSize: 0), on: link)
        wait("A asked for the other one") { requested.contains(other) }
        XCTAssertFalse(requested.contains(empty), "never a file_request for an empty file")
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingFiles[empty] == nil })

        // A new link looks for every missing blob: the empty one is written.
        link.close()
        wait("A dropped the link") { a.recorder.connectedCount == 0 }
        dropBlob()
        requested.removeAll()
        let again = try connect()
        wait("A asked again for the other one") { requested.contains(other) }
        XCTAssertFalse(requested.contains(empty), "never a file_request for an empty file")
        XCTAssertTrue(a.engine.files.exists(empty))
        again.close()
    }

    /// A peer streams every file of a share at once (Windows, Android and
    /// HarmonyOS all do). Past `maxConcurrentIncoming`, A lets the rest go
    /// by - and asks for each again once its stream has ended (a sender
    /// ignores a request for a file it is still streaming), then once more
    /// if that goes unanswered. All on the same link: no reconnect needed.
    func testFilesSkippedForWantOfASlotAreAskedForAgain() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        let peer = SoftwareIdentity()
        let link = try handshake(with: a, as: peer, named: "Peer", passcode: PassphraseAuth.deriveKey(passphrase: "pw"))
        var requested: [String] = []
        link.onMessage = { _, text in
            guard let envelope = Envelope.parse(text), envelope.type == Wire.MessageType.fileRequest,
                  let request = FileRequestMessage.parse(envelope.payload) else { return }
            requested.append(FileStore.key(request.fileHash))
        }
        // Registered, not "connected": a bare test peer sends no line, and the
        // connected count waits for one.
        wait("A registered the peer") { a.engine.queue.sync { a.engine.links.count == 1 } }
        link.goLive()

        // Two more files than A takes at once, two chunks each, Windows' way.
        let count = SyncEngine.maxConcurrentIncoming + 2
        let parts = (0..<count).map { i in [Data("file \(i), part one, ".utf8), Data("part two".utf8)] }
        let hashes = parts.map { ContentHash.sha256Hex($0[0] + $0[1]).uppercased() }
        let keys = hashes.map { FileStore.key($0) }
        func chunk(_ i: Int, _ index: Int) -> String {
            let message = FileChunkMessage(fileHash: hashes[i], chunkIndex: index, isLast: index == 1, dataBase64: parts[i][index].base64EncodedString())
            return Envelope(type: Wire.MessageType.fileChunk, payload: message.jsonString()).jsonString()
        }
        func stream(_ i: Int) { (0...1).forEach { link.send(chunk(i, $0)) } }
        func arrived(_ i: Int) -> Bool { a.engine.files.exists(hashes[i]) }
        func asked(_ i: Int) -> Int { requested.filter { $0 == keys[i] }.count }

        for i in 0..<count {
            let payload = FilePayload(fileName: "photo-\(i).jpg", fileHash: hashes[i], fileSize: Int64(parts[i][0].count + parts[i][1].count))
            let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer)
            link.send(Envelope(type: Wire.MessageType.entry, payload: entry.jsonString()).jsonString())
        }
        wait("A asked for each as it came") { (0..<count).allSatisfy { asked($0) == 1 } }

        // Every stream at once: A takes as many as it can, the rest go by.
        for index in 0...1 {
            for i in 0..<count { link.send(chunk(i, index)) }
        }
        let taken = SyncEngine.maxConcurrentIncoming
        wait("A has the ones it took") { (0..<taken).allSatisfy(arrived) }
        XCTAssertFalse(arrived(taken))
        wait("A asked again for the ones that went by") { (taken..<count).allSatisfy { asked($0) >= 2 } }
        XCTAssertTrue((0..<taken).allSatisfy { asked($0) == 1 }, "never again for one it has")

        // One is answered. The other request goes unanswered (as by a sender
        // still busy with it); a while later (backdated here) it is asked
        // for once more.
        stream(taken)
        wait("the first skipped file arrived") { arrived(taken) }
        let last = count - 1
        XCTAssertFalse(arrived(last))
        let before = asked(last)
        a.engine.queue.sync { a.engine.requestedAt[keys[last]] = Date(timeIntervalSinceNow: -SyncEngine.fileRetryInterval - 1) }
        wait("asked once more") { asked(last) > before }
        stream(last)
        wait("every file arrived") { (0..<count).allSatisfy(arrived) }
        // Each came meant for the clipboard; once its bytes are here only the
        // newest goes there - an older one must not replace it.
        wait("the newest reached the clipboard") { a.recorder.receivedEntries.contains { $0.0.type == Wire.EntryType.file && $0.1 != nil } }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let delivered = a.recorder.receivedEntries.filter { $0.0.type == Wire.EntryType.file && $0.1 != nil }
        XCTAssertEqual(delivered.compactMap { FilePayload.parse($0.0.content)?.fileHash }, [hashes[last]])
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingFiles.isEmpty && a.engine.skippedStreams.isEmpty })
        link.close()
    }

    /// A file no peer here has (its sender gone, its bytes deleted there) is
    /// asked for again only a few times, not every 15 s for as long as the
    /// app is open - each request a log line on every peer. A new link gets
    /// a few more tries.
    func testAFileNobodyHasIsAskedForAgainOnlyAFewTimes() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        let peer = SoftwareIdentity()
        let passcode = PassphraseAuth.deriveKey(passphrase: "pw")
        let bytes = Data("nobody has these".utf8)
        let hash = ContentHash.sha256Hex(bytes).uppercased()
        let key = FileStore.key(hash)
        var asked = 0
        func connect() throws -> PeerLink {
            let link = try handshake(with: a, as: peer, named: "Peer", passcode: passcode)
            link.onMessage = { _, text in
                guard let envelope = Envelope.parse(text), envelope.type == Wire.MessageType.fileRequest,
                      let request = FileRequestMessage.parse(envelope.payload), FileStore.key(request.fileHash) == key else { return }
                asked += 1
            }
            // Registered, not "connected": a bare test peer sends no line, and the
            // connected count waits for one.
            wait("A registered the peer") { a.engine.queue.sync { a.engine.links.count == 1 } }
            link.goLive()
            return link
        }
        // Each wait for an answer backdated here, rather than sat out.
        func unanswered() {
            a.engine.queue.sync { a.engine.requestedAt[key] = Date(timeIntervalSinceNow: -SyncEngine.fileRetryInterval - 1) }
        }
        func askedAgainUpToTheLimit(after first: Int) {
            for n in 1...SyncEngine.maxUnansweredRetries {
                unanswered()
                wait("asked again (\(n))") { asked == first + n }
            }
            unanswered()
            RunLoop.main.run(until: Date().addingTimeInterval(SyncEngine.tickInterval * 2 + 0.5))
            XCTAssertEqual(asked, first + SyncEngine.maxUnansweredRetries, "then no more")
        }

        let link = try connect()
        let payload = FilePayload(fileName: "gone.bin", fileHash: hash, fileSize: Int64(bytes.count))
        let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer)
        link.send(Envelope(type: Wire.MessageType.entry, payload: entry.jsonString()).jsonString())
        wait("asked for as it came") { asked == 1 }
        askedAgainUpToTheLimit(after: 1)

        link.close()
        wait("A dropped the link") { a.recorder.connectedCount == 0 }
        let again = try connect()
        let onNewLink = 1 + SyncEngine.maxUnansweredRetries + 1
        wait("asked for on the new link") { asked == onNewLink }
        askedAgainUpToTheLimit(after: onNewLink)
        XCTAssertNotNil(a.engine.queue.sync { a.engine.pendingFiles[key] }, "still waiting for it")
        again.close()
    }

    /// A streams at most `maxStreamsPerLink` files to one peer at a time
    /// (each holds over a megabyte in flight; the Share extension has about
    /// 120 MB), the rest in turn - each whole, and each once.
    func testFilesStreamToAPeerAFewAtATime() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        let peer = SoftwareIdentity()
        let link = try handshake(with: a, as: peer, named: "Peer", passcode: PassphraseAuth.deriveKey(passphrase: "pw"))
        var received: [String: Data] = [:]
        var open: Set<String> = []
        var mostOpen = 0
        link.onMessage = { _, text in
            guard let envelope = Envelope.parse(text), envelope.type == Wire.MessageType.fileChunk,
                  let chunk = FileChunkMessage.parse(envelope.payload), let bytes = Data(base64Encoded: chunk.dataBase64) else { return }
            let key = FileStore.key(chunk.fileHash)
            if chunk.chunkIndex == 0 {
                XCTAssertNil(received[key], "each file streamed once")
                received[key] = Data()
                open.insert(key)
                mostOpen = max(mostOpen, open.count)
            }
            received[key]?.append(bytes)
            if chunk.isLast { open.remove(key) }
        }
        // Registered, not "connected": a bare test peer sends no line, and the
        // connected count waits for one.
        wait("A registered the peer") { a.engine.queue.sync { a.engine.links.count == 1 } }
        link.goLive()

        // Shared all at once, a few chunks each.
        let count = SyncEngine.maxStreamsPerLink * 2 + 1
        let sources = (0..<count).map { i in Data(repeating: UInt8(i), count: Wire.fileChunkSize * 2 + 100 * i + 1) }
        var sent: [XCTestExpectation] = []
        for (i, bytes) in sources.enumerated() {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).bin")
            try bytes.write(to: url)
            let done = expectation(description: "file \(i) sent")
            a.engine.sendFile(at: url, name: "file-\(i).bin", moveIntoStore: true) { result in
                if case .sent = result { done.fulfill() } else { XCTFail("\(result)") }
            }
            sent.append(done)
        }
        wait(for: sent, timeout: 20)
        let keys = sources.map { ContentHash.sha256Hex($0) }
        wait("the peer has every file", timeout: 60) { keys.allSatisfy { received[$0] != nil && !open.contains($0) } }
        for (key, bytes) in zip(keys, sources) { XCTAssertEqual(received[key], bytes) }
        XCTAssertLessThanOrEqual(mostOpen, SyncEngine.maxStreamsPerLink)
        wait("A's streams all ended") { a.engine.queue.sync { a.engine.streaming.isEmpty && a.engine.streamsRunning.isEmpty && a.engine.streamsQueued.isEmpty } }
        link.close()
    }

    /// Every message A sends a freshly connected peer, up to its history_batch.
    private func firstMessages(of a: Node) throws -> [Envelope] {
        let link = try handshake(with: a, as: SoftwareIdentity(), named: "Reader", passcode: PassphraseAuth.deriveKey(passphrase: "pw"))
        var got: [Envelope] = []
        link.onMessage = { _, text in
            if let envelope = Envelope.parse(text) { got.append(envelope) }
        }
        // What A sends while this side is held waits for goLive, in order.
        link.goLive()
        wait("the history batch arrived") { got.contains { $0.type == Wire.MessageType.historyBatch } }
        link.close()
        wait("A dropped the reader") { a.engine.queue.sync { a.engine.links.isEmpty } }
        return got
    }

    /// A history of 2 or more entries is announced by a history_head sent just
    /// before the (unchanged) history_batch; one entry, or none, gets no head.
    func testTheHistoryHeadComesFirstAndOnlyForTwoOrMoreEntries() throws {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }

        // Nothing yet, then one entry: a batch alone.
        XCTAssertEqual(try firstMessages(of: a).map(\.type), [Wire.MessageType.historyBatch])
        a.engine.sendText("only one")
        wait("A has it") { a.recorder.items.count == 1 }
        XCTAssertEqual(try firstMessages(of: a).map(\.type), [Wire.MessageType.historyBatch], "no head for one entry")

        // Three entries: head, then batch.
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("second")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("third")
        wait("A has three") { a.recorder.items.count == 3 }
        let messages = try firstMessages(of: a)
        XCTAssertEqual(messages.map(\.type), [Wire.MessageType.historyHead, Wire.MessageType.historyBatch])

        let head = try XCTUnwrap(HistoryHead.parse(messages[0].payload))
        let batch = try XCTUnwrap(ClipboardEntry.parseList(messages[1].payload))
        XCTAssertEqual(batch.map(\.content), ["only one", "second", "third"], "the batch is unchanged: oldest first")
        XCTAssertEqual(head.keys, batch.reversed().map(DeletedStore.key(of:)), "the same entries, newest first")
        XCTAssertEqual(head.newest, batch.last, "the newest entry, signature and all")
        XCTAssertNotNil(EntrySigning.verified(head.newest))
    }

    /// A's head and batch reach another engine over a real link: B ends with
    /// ONE stack of the same size the head announced, and the clipboard hears
    /// the newest item once.
    func testAHeadAndBatchOverARealLinkMakeOneStack() throws {
        let (a, b) = makePair()
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        a.engine.enterForeground()
        a.engine.sendText("first")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("second")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("third")
        wait("A has history") { a.recorder.items.count == 3 }

        b.engine.enterForeground()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        wait("B caught up") { b.recorder.items.count == 3 }
        Thread.sleep(forTimeInterval: 0.5)

        let snap = b.engine.queue.sync { b.engine.buildSnapshot() }
        XCTAssertEqual(snap.groups.count, 1)
        XCTAssertEqual(snap.groups.first?.memberIDs.count, 3)
        XCTAssertNil(snap.groups.first?.expectedSize, "the batch arrived: the real count")
        XCTAssertEqual(StackPlanner.rows(items: snap.items, groups: snap.groups).first?.stack?.hiddenCount, 2)
        XCTAssertEqual(b.recorder.receivedEntries.map(\.0.content), ["third"], "applied once")
    }

    // MARK: - Sync version 2

    /// Everything a node sends a scripted peer, in order.
    private final class Inbox {
        private let lock = NSLock()
        private var all: [Envelope] = []
        func add(_ envelope: Envelope) { lock.lock(); all.append(envelope); lock.unlock() }
        var messages: [Envelope] { lock.lock(); defer { lock.unlock() }; return all }
        var types: [String] { messages.map(\.type) }
        func messages(ofType type: String) -> [Envelope] { messages.filter { $0.type == type } }
    }

    /// A peer the test plays itself: a real link to a node, announcing `protocolVersion`.
    private struct ScriptedPeer {
        let identity: SoftwareIdentity
        let link: PeerLink
        let inbox: Inbox

        func send(_ type: String, _ payload: String) {
            link.send(Envelope(type: type, payload: payload).jsonString())
        }

        func sign(_ content: String, at seconds: TimeInterval) throws -> ClipboardEntry {
            try EntrySigning.sign(content: content, type: Wire.EntryType.text, identity: identity,
                                  timestamp: DotNetTimestamp.now(Date(timeIntervalSince1970: seconds)))
        }

        /// `count` entries signed by this peer, one second apart from `start`, oldest first.
        func batch(_ count: Int, start: TimeInterval = 1_790_000_000, label: String = "item") throws -> [ClipboardEntry] {
            try (0..<count).map { try sign("\(label) \($0)", at: start + TimeInterval($0)) }
        }
    }

    /// A node that is up, with the passcode scripted peers use, ready to be dialled.
    private func startedNode() -> Node {
        let (a, _) = makePair()
        setPasscode(a, "pw")
        a.engine.enterForeground()
        wait("A listening") { a.engine.queue.sync { a.engine.status.listening } }
        return a
    }

    /// `caps`: what the peer's handshake names - a current build's by default;
    /// none for an older build.
    private func connect(_ node: Node, protocolVersion: Int?, caps: [String] = Wire.Caps.current, as identity: SoftwareIdentity = SoftwareIdentity()) throws -> ScriptedPeer {
        let link = try handshake(with: node, as: identity, named: "Scripted", passcode: PassphraseAuth.deriveKey(passphrase: "pw"), protocolVersion: protocolVersion, caps: caps)
        let inbox = Inbox()
        link.onMessage = { _, text in
            if let envelope = Envelope.parse(text) { inbox.add(envelope) }
        }
        link.goLive()
        return ScriptedPeer(identity: identity, link: link, inbox: inbox)
    }

    private func waitRegistered(_ node: Node, count: Int = 1) {
        wait("\(count) peer(s) registered") { node.engine.queue.sync { node.engine.links.count == count } }
    }

    private func sig(_ entry: ClipboardEntry) -> String { DeletedStore.key(of: entry) }

    /// A peer whose copy of a file keeps failing the hash check is asked for it
    /// twice, then not again until it connects anew: the whole file was
    /// downloaded over and over for nothing.
    func testAPeerWhoseCopyOfAFileIsCorruptIsAskedTwiceThenNotAgain() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: nil)
        waitRegistered(a)
        let real = Data("the real bytes".utf8)
        let payload = FilePayload(fileName: "notes.txt", fileHash: ContentHash.sha256Hex(real).uppercased(), fileSize: Int64(real.count))
        let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer.identity)
        // Every request is answered with other bytes of the same size.
        let inbox = peer.inbox
        peer.link.onMessage = { link, text in
            guard let envelope = Envelope.parse(text) else { return }
            inbox.add(envelope)
            guard envelope.type == Wire.MessageType.fileRequest else { return }
            let chunk = FileChunkMessage(fileHash: payload.fileHash, chunkIndex: 0, isLast: true, dataBase64: Data("the fake bytes".utf8).base64EncodedString())
            link.send(Envelope(type: Wire.MessageType.fileChunk, payload: chunk.jsonString()).jsonString())
        }
        peer.send(Wire.MessageType.entry, entry.jsonString())

        wait("asked twice") { inbox.messages(ofType: Wire.MessageType.fileRequest).count == 2 }
        // Past a retry tick: still twice.
        RunLoop.main.run(until: Date().addingTimeInterval(SyncEngine.tickInterval + 1))
        XCTAssertEqual(inbox.messages(ofType: Wire.MessageType.fileRequest).count, 2, "not a third time")
        XCTAssertFalse(a.engine.files.exists(payload.fileHash))
        XCTAssertEqual(a.engine.queue.sync { a.engine.badCopies[FileStore.key(payload.fileHash)]?[peer.identity.publicKeyBase64] }, SyncEngine.maxBadCopies)
    }

    /// No fixed cap on a file's size any more: what stops a peer streaming
    /// until the disk is full is the size its signed entry declared. A stream
    /// longer than that is abandoned - even one whose bytes match the hash.
    func testAStreamLongerThanTheDeclaredSizeIsAbandoned() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: nil)
        waitRegistered(a)
        let real = Data("the real bytes".utf8)
        let payload = FilePayload(fileName: "short.txt", fileHash: ContentHash.sha256Hex(real).uppercased(), fileSize: 4)
        let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer.identity)
        let inbox = peer.inbox
        peer.link.onMessage = { link, text in
            guard let envelope = Envelope.parse(text) else { return }
            inbox.add(envelope)
            guard envelope.type == Wire.MessageType.fileRequest else { return }
            let chunk = FileChunkMessage(fileHash: payload.fileHash, chunkIndex: 0, isLast: true, dataBase64: real.base64EncodedString())
            link.send(Envelope(type: Wire.MessageType.fileChunk, payload: chunk.jsonString()).jsonString())
        }
        peer.send(Wire.MessageType.entry, entry.jsonString())

        wait("asked for the bytes") { inbox.messages(ofType: Wire.MessageType.fileRequest).count >= 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(a.engine.files.exists(payload.fileHash), "14 bytes where 4 were declared")
        XCTAssertNil(a.engine.queue.sync { a.engine.incoming[FileStore.key(payload.fileHash)] }, "the transfer was dropped")
    }

    func testTheHandshakeCarriesCaps() throws {
        let a = startedNode()
        let newer = try connect(a, protocolVersion: Wire.protocolVersion)
        let older = try connect(a, protocolVersion: Wire.protocolVersion, caps: ["file-ack"])
        waitRegistered(a, count: 2)
        XCTAssertEqual(newer.link.peerCaps, Set(Wire.Caps.current), "the node sends this build's caps")
        let seen = a.engine.queue.sync { (a.engine.links[newer.identity.publicKeyBase64], a.engine.links[older.identity.publicKeyBase64]) }
        XCTAssertEqual(seen.0?.keeps25, false)
        XCTAssertEqual(seen.0?.takesBigFiles, true)
        XCTAssertEqual(seen.1?.keeps25, true, "a version 2 build without history-100")
        XCTAssertEqual(seen.1?.takesBigFiles, false)
    }

    /// An older build that keeps 25 items is sent the newest 25 keys only, and
    /// after it deletes items, nothing at or before the newest of them - its
    /// Clear all no longer pulls older items back. Upgrading drops the floor.
    func testAnOlderPeerThatKeeps25GetsTheNewest25AboveItsFloor() throws {
        let a = startedNode()
        let feeder = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let entries = try feeder.batch(30)
        for entry in entries { feeder.send(Wire.MessageType.entry, entry.jsonString()) }
        func held() -> Int { a.engine.queue.sync { a.engine.history.entries.count } }
        wait("A holds 30") { held() == 30 }
        let newestFirst = Array(entries.reversed())

        let older = try connect(a, protocolVersion: Wire.protocolVersion, caps: [])
        let olderId = older.identity.publicKeyBase64
        waitRegistered(a, count: 2)
        wait("A sent its head") { !older.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        let head = try XCTUnwrap(HistoryHeadV2.parse(older.inbox.messages(ofType: Wire.MessageType.historyHead)[0].payload))
        XCTAssertEqual(head.keys, newestFirst.prefix(25).map(sig))

        // Clear all on the older build: its 25.
        older.send(Wire.MessageType.delete, KeysMessage(keys: newestFirst.prefix(25).map(sig)).jsonString())
        wait("A removed them") { held() == 5 }
        XCTAssertEqual(a.engine.queue.sync { a.engine.floors.floor(for: olderId) }, HistoryHeadV2.unixMilliseconds(of: newestFirst[0]))
        func headFor(_ id: String) throws -> [ClipboardEntry] {
            let link = try XCTUnwrap(a.engine.queue.sync { a.engine.links[id] })
            return a.engine.queue.sync { a.engine.headEntries(for: link) }
        }
        XCTAssertEqual(try headFor(olderId), [], "the five older ones are not offered again")
        XCTAssertEqual(try headFor(feeder.identity.publicKeyBase64).count, 5, "a current build still gets everything")

        // Something new still goes.
        let fresh = try feeder.sign("fresh", at: 1_790_000_100)
        feeder.send(Wire.MessageType.entry, fresh.jsonString())
        wait("A holds the new one") { held() == 6 }
        XCTAssertEqual(try headFor(olderId).map(\.content), ["fresh"])

        // A delete from a current build sets no floor.
        feeder.send(Wire.MessageType.delete, KeysMessage(keys: [sig(fresh)]).jsonString())
        wait("A removed it") { held() == 5 }
        XCTAssertNil(a.engine.queue.sync { a.engine.floors.floor(for: feeder.identity.publicKeyBase64) })

        // Removed here: its floor goes too.
        a.engine.untrustDevice(olderId)
        XCTAssertNil(a.engine.queue.sync { a.engine.floors.floor(for: olderId) })
    }

    /// An older build keeps its floor across reconnects; once it connects
    /// with history-100 (updated), the floor is gone.
    func testTheFloorGoesWhenThePeerConnectsWithHistory100() throws {
        let a = startedNode()
        let peer = SoftwareIdentity()
        let id = peer.publicKeyBase64
        a.engine.queue.sync { a.engine.floors.raise(id, to: 1_790_000_000_000) }

        let older = try connect(a, protocolVersion: Wire.protocolVersion, caps: [], as: peer)
        waitRegistered(a)
        wait("A sent its head") { !older.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        XCTAssertEqual(a.engine.queue.sync { a.engine.floors.floor(for: id) }, 1_790_000_000_000, "still an older build")
        older.link.close()
        wait("A dropped the link") { a.engine.queue.sync { a.engine.links.isEmpty } }

        let updated = try connect(a, protocolVersion: Wire.protocolVersion, as: peer)
        waitRegistered(a)
        wait("A sent its head") { !updated.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        XCTAssertNil(a.engine.queue.sync { a.engine.floors.floor(for: id) })
    }

    /// A file over 1 GiB is never offered to a peer without big-files: no
    /// entry, nothing in its head, no stream.
    func testAFileOver1GiBIsNotOfferedToAPeerWithoutBigFiles() throws {
        let a = startedNode()
        let newer = try connect(a, protocolVersion: Wire.protocolVersion)
        let older = try connect(a, protocolVersion: Wire.protocolVersion, caps: ["file-ack"])
        waitRegistered(a, count: 2)
        wait("both heads sent") {
            !newer.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty && !older.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty
        }

        // A stored file one byte over 1 GiB (sparse: nothing is written).
        let hash = String(repeating: "b", count: 64)
        let url = a.engine.files.url(for: hash)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(Wire.legacyMaxFileBytes) + 1)
        try handle.close()
        let payload = FilePayload(fileName: "disk.iso", fileHash: hash.uppercased(), fileSize: Wire.legacyMaxFileBytes + 1)
        a.engine.queue.sync { _ = a.engine.broadcast(content: payload.jsonString(), type: Wire.EntryType.file, name: "disk.iso", completion: nil) }

        wait("the current build got the entry") { !newer.inbox.messages(ofType: Wire.MessageType.entry).isEmpty }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(older.inbox.messages(ofType: Wire.MessageType.entry).isEmpty, "no entry for the older build")

        let links = a.engine.queue.sync { (a.engine.links[newer.identity.publicKeyBase64]!, a.engine.links[older.identity.publicKeyBase64]!) }
        XCTAssertEqual(a.engine.queue.sync { a.engine.headEntries(for: links.0) }.count, 1)
        XCTAssertEqual(a.engine.queue.sync { a.engine.headEntries(for: links.1) }, [], "nor in its head")
        XCTAssertTrue(a.engine.queue.sync { a.engine.mayStream(hash: hash, to: links.0) })
        XCTAssertFalse(a.engine.queue.sync { a.engine.mayStream(hash: hash, to: links.1) }, "nor streamed, asked for or not")
        XCTAssertTrue(a.engine.queue.sync { a.engine.historyBatchEntries(for: links.1) }.isEmpty)
        try? FileManager.default.removeItem(at: url)
    }

    /// A file's hash is worked out as its bytes are written: a stream the
    /// sender restarts part way (chunk 0 again) starts that hash over with the
    /// file, so the file arrives and verifies as if sent once.
    func testARestartedStreamStillVerifies() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: nil)
        waitRegistered(a)
        let parts = [Data("the real ".utf8), Data("bytes, in two chunks".utf8)]
        let real = parts[0] + parts[1]
        let payload = FilePayload(fileName: "notes.txt", fileHash: ContentHash.sha256Hex(real).uppercased(), fileSize: Int64(real.count))
        let entry = try EntrySigning.sign(content: payload.jsonString(), type: Wire.EntryType.file, identity: peer.identity)
        func chunk(_ index: Int, _ data: Data, last: Bool) -> String {
            let message = FileChunkMessage(fileHash: payload.fileHash, chunkIndex: index, isLast: last, dataBase64: data.base64EncodedString())
            return Envelope(type: Wire.MessageType.fileChunk, payload: message.jsonString()).jsonString()
        }
        let inbox = peer.inbox
        var answered = false
        peer.link.onMessage = { link, text in
            guard let envelope = Envelope.parse(text) else { return }
            inbox.add(envelope)
            guard envelope.type == Wire.MessageType.fileRequest, !answered else { return }
            answered = true
            // Two chunks of other bytes, then the whole stream from the start.
            link.send(chunk(0, Data("stale start".utf8), last: false))
            link.send(chunk(1, Data("stale middle".utf8), last: false))
            link.send(chunk(0, parts[0], last: false))
            link.send(chunk(1, parts[1], last: true))
        }
        peer.send(Wire.MessageType.entry, entry.jsonString())

        wait("the file arrived") { a.engine.files.exists(payload.fileHash) }
        let stored = try XCTUnwrap(a.engine.files.url(for: FileStore.key(payload.fileHash)))
        XCTAssertEqual(try Data(contentsOf: stored), real)
        XCTAssertEqual(inbox.messages(ofType: Wire.MessageType.fileRequest).count, 1, "never asked again")
        XCTAssertNil(a.engine.queue.sync { a.engine.badCopies[FileStore.key(payload.fileHash)] })
    }

    func testTheHandshakeSaysWhichSyncVersionEachSideSpeaks() throws {
        let a = startedNode()
        let newer = try connect(a, protocolVersion: Wire.protocolVersion)
        let older = try connect(a, protocolVersion: nil)
        waitRegistered(a, count: 2)
        XCTAssertEqual(newer.link.negotiatedProtocol, 2, "both announced 2")
        XCTAssertEqual(older.link.negotiatedProtocol, 1, "this node announced 2, the peer nothing")
        XCTAssertEqual(a.engine.queue.sync { a.engine.links[newer.identity.publicKeyBase64]?.speaksV2 }, true)
        XCTAssertEqual(a.engine.queue.sync { a.engine.links[older.identity.publicKeyBase64]?.speaksV2 }, false)
    }

    func testAVersion2ConnectionStartsWithAHeadOfKeysAndNoBatch() throws {
        let a = startedNode()
        a.engine.sendText("one")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("two")
        wait("A has two") { a.recorder.items.count == 2 }
        let mine = a.recorder.items // newest first

        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        wait("A sent its head") { !peer.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        XCTAssertEqual(peer.inbox.types, [Wire.MessageType.historyHead], "no history_batch: the peer asks for what it lacks")
        let payload = peer.inbox.messages[0].payload
        let head = try XCTUnwrap(HistoryHeadV2.parse(payload))
        XCTAssertEqual(head.keys, mine.map { sig($0.entry) })
        XCTAssertEqual(head.times, mine.map { HistoryHeadV2.unixMilliseconds(of: $0.entry) })
        XCTAssertEqual(head.deleted, [])
        XCTAssertEqual(Set((WireJSON.object(payload) ?? [:]).keys), ["Keys", "Times", "Deleted"])
    }

    func testAVersion2HeadIsSentEvenWithNothingToSay() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        wait("A sent its head") { !peer.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        let payload = peer.inbox.messages[0].payload
        XCTAssertEqual(HistoryHeadV2.parse(payload), HistoryHeadV2(keys: [], times: [], deleted: []))
        XCTAssertEqual(WireJSON.object(payload)?["Keys"] as? [String], [])
        XCTAssertEqual(WireJSON.object(payload)?["Deleted"] as? [String], [])
    }

    func testTheHeadListsWhatThisDeviceDeleted() throws {
        let a = startedNode()
        a.engine.sendText("keep")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("drop")
        wait("A has two") { a.recorder.items.count == 2 }
        let dropped = try XCTUnwrap(a.recorder.items.first { $0.entry.content == "drop" })
        a.engine.deleteItem(id: dropped.id)
        wait("A deleted it") { a.recorder.items.count == 1 }

        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        wait("A sent its head") { !peer.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        let head = try XCTUnwrap(HistoryHeadV2.parse(peer.inbox.messages[0].payload))
        XCTAssertEqual(head.keys, [sig(try XCTUnwrap(a.recorder.items.first).entry)])
        XCTAssertEqual(head.deleted, [sig(dropped.entry)])
    }

    func testTwoRequestsGoOutBackToBackAndAreAnsweredInOrder() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(4).reversed())
        let keys = newestFirst.map(sig)
        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())

        // Two requests, before any answer: the newest key alone (C), then the rest.
        wait("two requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        let asked = try peer.inbox.messages(ofType: Wire.MessageType.historyRequest).map { try XCTUnwrap(KeysMessage.parse($0.payload)).keys }
        XCTAssertEqual(asked, [[keys[0]], Array(keys.dropFirst())])

        // The first answer: C lands on the clipboard, and the stack shows with the full badge.
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("C is in") { a.recorder.items.count == 1 }
        wait("C reached the clipboard") { a.recorder.receivedEntries.count == 1 }
        var snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertEqual(snap.groups.first?.expectedSize, 4)

        // The second: the rest, and nothing more on the clipboard.
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(Array(newestFirst.dropFirst())))
        wait("all four are in") { a.recorder.items.count == 4 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["item 3"], "the clipboard heard C only")
        snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertEqual(snap.groups.count, 1)
        XCTAssertEqual(snap.groups.first?.memberIDs.count, 4)
        XCTAssertNil(snap.groups.first?.expectedSize)
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingKeys.isEmpty && a.engine.peerSyncs.values.allSatisfy { $0.requests.isEmpty } })
        XCTAssertEqual(peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count, 2, "nothing asked twice")
    }

    func testKeysWeHaveAreNotAskedForAgain() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(3).reversed())
        a.engine.queue.sync { _ = a.engine.history.add(newestFirst[1]) }

        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("two requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        let asked = try peer.inbox.messages(ofType: Wire.MessageType.historyRequest).map { try XCTUnwrap(KeysMessage.parse($0.payload)).keys }
        XCTAssertEqual(asked, [[sig(newestFirst[0])], [sig(newestFirst[2])]])
    }

    func testABatchNobodyAskedForIsHandledLikeAVersion1Batch() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let entries = try peer.batch(3)
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(entries))
        wait("all three are in") { a.recorder.items.count == 3 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["item 2"], "the newest new item, as in the old exchange")
        XCTAssertEqual(a.engine.queue.sync { a.engine.buildSnapshot().groups.count }, 1)
    }

    func testARequestNobodyAnswersIsGivenUpOnAndTheStackStopsWaiting() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(3).reversed())
        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("two requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("C is in") { a.recorder.items.count == 1 }
        XCTAssertEqual(a.engine.queue.sync { a.engine.buildSnapshot().groups.first?.expectedSize }, 3)

        // Too early: nothing happens.
        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date()) }
        XCTAssertEqual(a.engine.queue.sync { a.engine.pendingKeys.count }, 2)

        // 90 seconds later: the request and its keys are dropped, and the stack stops waiting.
        // The request stays in the queue as an expired marker: the peer still answers it.
        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date().addingTimeInterval(Wire.requestTimeout + 1)) }
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingKeys.isEmpty })
        XCTAssertTrue(a.engine.queue.sync { a.engine.peerSyncs.values.allSatisfy { !$0.hasOpenRequests } }, "a marker is no open request")
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).map(\.expired) }, [true], "the marker waits for its answer")
        let snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertNil(snap.blocks.first?.expectedSize)
        XCTAssertTrue(snap.groups.isEmpty, "C alone is a single card")
        XCTAssertEqual(peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count, 2, "no retry on the same connection")

        // Markers are not counted again, and do not end anything a second time.
        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date().addingTimeInterval(2 * Wire.requestTimeout)) }
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).count }, 1)
    }

    /// The peer answers one request after another: each request's 90 seconds run
    /// from the answer before it, so a long catch-up whose last answer comes well
    /// over 90 seconds after the head still makes ONE stack.
    func testSlowSerialAnswersStillJoinOneStack() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(10).reversed())
        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        // C alone, then 4 + 4 + 1.
        wait("four requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 4 }
        let link = try XCTUnwrap(a.engine.queue.sync { a.engine.peerSyncs.values.first?.link })
        let start = Date()
        func answer(_ entries: ArraySlice<ClipboardEntry>, after seconds: TimeInterval) {
            a.engine.queue.sync { a.engine.handleHistoryAnswer(Array(entries), from: link, now: start.addingTimeInterval(seconds)) }
        }
        func expire(after seconds: TimeInterval) {
            a.engine.queue.sync { a.engine.expireHistoryRequests(now: start.addingTimeInterval(seconds)) }
        }

        answer(newestFirst[0..<1], after: 0)
        answer(newestFirst[1..<5], after: 80)
        // 150 s after the requests went out, but only 70 s after the last answer.
        expire(after: 150)
        XCTAssertEqual(a.engine.queue.sync { a.engine.pendingKeys.count }, 5, "nothing given up on")
        answer(newestFirst[5..<9], after: 160)
        expire(after: 240)
        answer(newestFirst[9..<10], after: 245)

        let snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertEqual(snap.groups.count, 1)
        XCTAssertEqual(snap.groups.first?.memberIDs.count, 10)
        XCTAssertNil(snap.groups.first?.expectedSize)
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingKeys.isEmpty && a.engine.peerSyncs.values.allSatisfy { $0.requests.isEmpty } })
    }

    /// A peer that stops answering: 90 seconds after its last answer every request
    /// still waiting on it is given up on together, and the stack stops waiting.
    func testAStalledPeerGivesUpEveryWaitingRequestTogether() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(10).reversed())
        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("four requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 4 }
        let link = try XCTUnwrap(a.engine.queue.sync { a.engine.peerSyncs.values.first?.link })
        let start = Date()
        a.engine.queue.sync { a.engine.handleHistoryAnswer([newestFirst[0]], from: link, now: start) }
        a.engine.queue.sync { a.engine.handleHistoryAnswer(Array(newestFirst[1..<5]), from: link, now: start.addingTimeInterval(80)) }
        XCTAssertEqual(a.engine.queue.sync { a.engine.buildSnapshot().groups.first?.expectedSize }, 10)

        a.engine.queue.sync { a.engine.expireHistoryRequests(now: start.addingTimeInterval(80 + Wire.requestTimeout + 1)) }
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingKeys.isEmpty })
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).map(\.expired) }, [true, true])
        let snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertEqual(snap.groups.first?.memberIDs.count, 5)
        XCTAssertNil(snap.groups.first?.expectedSize, "the stack stopped waiting")
    }

    /// The answer that comes after the 90 seconds is not a version 1 batch: it pops
    /// its marker and only stores what is new. Nothing reaches the clipboard minutes later.
    func testALateAnswerToAnExpiredRequestPopsItsMarkerAndTouchesNoClipboard() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(3).reversed())
        peer.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("two requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        // Neither request is answered in time.
        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date().addingTimeInterval(Wire.requestTimeout + 1)) }
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).count }, 2, "both stay as markers")
        XCTAssertTrue(a.engine.queue.sync { a.engine.pendingKeys.isEmpty })

        // The late answer to the first (the convenience request): stored, not applied.
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("it is stored") { a.recorder.items.count == 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(a.recorder.receivedEntries.isEmpty, "nothing on the clipboard, no notification")
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).count }, 1, "its marker is gone, the other one is next")
        XCTAssertTrue(a.engine.queue.sync { a.engine.buildSnapshot().blocks.isEmpty }, "no block and no stack")

        // The second one's too.
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(Array(newestFirst.dropFirst())))
        wait("all three are stored") { a.recorder.items.count == 3 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(a.recorder.receivedEntries.isEmpty)
        XCTAssertTrue(a.engine.queue.sync { a.engine.peerSyncs.values.allSatisfy { $0.requests.isEmpty } })
        XCTAssertTrue(a.engine.queue.sync { a.engine.buildSnapshot().blocks.isEmpty })
    }

    /// The marker leaves the queue with the connection: nothing is asked of anyone else for it.
    func testAnExpiredMarkerIsDroppedWithItsConnectionAndAsksNobodyElse() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(2).reversed())
        let head = HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString()
        second.send(Wire.MessageType.historyHead, head)
        wait("the second peer is asked") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        first.send(Wire.MessageType.historyHead, head)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(first.inbox.messages(ofType: Wire.MessageType.historyRequest).isEmpty, "being asked of the second peer")

        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date().addingTimeInterval(Wire.requestTimeout + 1)) }
        second.link.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(first.inbox.messages(ofType: Wire.MessageType.historyRequest).isEmpty, "given up on: not asked of someone else")
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.count }, 1)
        XCTAssertTrue(a.engine.queue.sync { a.engine.peerSyncs.values.allSatisfy { $0.requests.isEmpty } })
    }

    func testWhenAConnectionClosesItsKeysAreAskedOfTheOtherPeer() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(3).reversed())
        let keys = newestFirst.map(sig)
        let head = HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString()

        first.send(Wire.MessageType.historyHead, head)
        wait("the first peer is asked") { first.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        second.send(Wire.MessageType.historyHead, head)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(second.inbox.messages(ofType: Wire.MessageType.historyRequest).isEmpty, "already asked of the first: not asked twice")

        first.link.close()
        wait("the other peer is asked") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        let asked = try second.inbox.messages(ofType: Wire.MessageType.historyRequest).flatMap { try XCTUnwrap(KeysMessage.parse($0.payload)).keys }
        XCTAssertEqual(asked, keys)
        XCTAssertEqual(a.engine.queue.sync { Set(a.engine.pendingKeys.keys) }, Set(keys))
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.count }, 1, "the closed connection's state is gone")
    }

    func testARequestIsAnsweredWithOneBatchNewestFirst() throws {
        let a = startedNode()
        a.engine.sendText("one")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("two")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("three")
        wait("A has three") { a.recorder.items.count == 3 }
        let keyOf = Dictionary(uniqueKeysWithValues: a.recorder.items.map { ($0.entry.content, sig($0.entry)) })

        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        wait("A sent its head") { !peer.inbox.messages(ofType: Wire.MessageType.historyHead).isEmpty }
        func answers() -> [Envelope] { peer.inbox.messages(ofType: Wire.MessageType.historyBatch) }
        func contents(_ envelope: Envelope) -> [String]? { ClipboardEntry.parseList(envelope.payload)?.map(\.content) }
        func ask(_ keys: [String]) { peer.send(Wire.MessageType.historyRequest, KeysMessage(keys: keys).jsonString()) }

        ask([keyOf["one"] ?? "", "no such key", keyOf["three"] ?? ""])
        wait("one batch") { answers().count == 1 }
        XCTAssertEqual(contents(answers()[0]), ["three", "one"], "newest first, the unknown key skipped")

        ask(["no such key"])
        wait("an empty answer") { answers().count == 2 }
        XCTAssertEqual(contents(answers()[1]), [], "an empty array, so the asker stops waiting")

        // Two requests in a row come back in the order asked.
        ask([keyOf["two"] ?? ""])
        ask([keyOf["one"] ?? "", keyOf["three"] ?? ""])
        wait("two more") { answers().count == 4 }
        XCTAssertEqual(contents(answers()[2]), ["two"])
        XCTAssertEqual(contents(answers()[3]), ["three", "one"])

        // Only the first 100 keys count.
        ask((0..<100).map { "missing-\($0)" } + [keyOf["two"] ?? ""])
        wait("a fifth answer") { answers().count == 5 }
        XCTAssertEqual(contents(answers()[4]), [], "the 101st key is ignored")
    }

    func testALocalDeleteIsSentToVersion2PeersOnly() throws {
        let a = startedNode()
        a.engine.sendText("one")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("two")
        wait("A has two") { a.recorder.items.count == 2 }
        let mine = a.recorder.items // newest first

        let newer = try connect(a, protocolVersion: Wire.protocolVersion)
        let older = try connect(a, protocolVersion: nil)
        waitRegistered(a, count: 2)
        wait("the old exchange reached the older peer") { older.inbox.messages(ofType: Wire.MessageType.historyBatch).count == 1 }
        XCTAssertEqual(older.inbox.types, [Wire.MessageType.historyHead, Wire.MessageType.historyBatch], "a version 1 peer gets head and the whole batch")

        a.engine.deleteItem(id: mine[0].id)
        wait("the newer peer is told") { newer.inbox.messages(ofType: Wire.MessageType.delete).count == 1 }
        XCTAssertEqual(KeysMessage.parse(newer.inbox.messages(ofType: Wire.MessageType.delete)[0].payload)?.keys, [sig(mine[0].entry)])

        a.engine.clearHistory()
        wait("told again for clear-all") { newer.inbox.messages(ofType: Wire.MessageType.delete).count == 2 }
        XCTAssertEqual(KeysMessage.parse(newer.inbox.messages(ofType: Wire.MessageType.delete)[1].payload)?.keys, [sig(mine[1].entry)])

        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(newer.inbox.types, [Wire.MessageType.historyHead, Wire.MessageType.delete, Wire.MessageType.delete])
        XCTAssertEqual(older.inbox.types, [Wire.MessageType.historyHead, Wire.MessageType.historyBatch], "an older peer is never sent a delete or a request")
    }

    func testADeleteAndAHeadsDeletedListFromAPeerRemoveItemsAndLeaveTheClipboardAlone() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let entries = try peer.batch(3)
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(entries))
        wait("all three are in") { a.recorder.items.count == 3 }
        wait("the newest is on the clipboard") { a.recorder.receivedEntries.count == 1 }

        peer.send(Wire.MessageType.delete, KeysMessage(keys: [sig(entries[1]), "a key we never had"]).jsonString())
        wait("the item is gone") { a.recorder.items.map(\.entry.content) == ["item 2", "item 0"] }
        XCTAssertTrue(DeletedStore(directory: a.dir).contains(entries[1]), "remembered, so it cannot come back")

        peer.send(Wire.MessageType.historyHead, HistoryHeadV2(keys: [], times: [], deleted: [sig(entries[2])]).jsonString())
        wait("the head's deleted key took effect") { a.recorder.items.map(\.entry.content) == ["item 0"] }

        // Offered again, it stays out.
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(entries))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(a.recorder.items.map(\.entry.content), ["item 0"])
        XCTAssertEqual(a.recorder.receivedEntries.count, 1, "no delete ever touches the clipboard")
    }

    func testAVersion1PeerGetsTheOldExchangeAndItsOlderItemsAreStoredQuietly() throws {
        let a = startedNode()
        a.engine.sendText("mine")
        wait("A has one") { a.recorder.items.count == 1 }
        let peer = try connect(a, protocolVersion: nil)
        waitRegistered(a)
        // All older than "mine".
        let entries = try peer.batch(3, start: 1_700_000_000, label: "old")
        peer.send(Wire.MessageType.historyHead, try XCTUnwrap(HistoryHead.make(newestFirst: Array(entries.reversed()))).jsonString())
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(entries))
        wait("caught up") { a.recorder.items.count == 4 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        XCTAssertTrue(a.recorder.receivedEntries.isEmpty, "nothing newer than 'mine': the clipboard keeps it")
        let snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertTrue(snap.groups.isEmpty, "stored by time, no stack")
        XCTAssertEqual(snap.items.first?.entry.content, "mine")
        XCTAssertEqual(peer.inbox.types, [Wire.MessageType.historyBatch], "one entry here: the batch alone, and no request or delete")

        // Something newer from it still lands, as before.
        let newer = try peer.sign("newer", at: 4_000_000_000)
        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newer]))
        wait("the newer item is applied") { a.recorder.receivedEntries.map(\.0.content) == ["newer"] }

        // A delete means nothing on a version 1 connection.
        peer.send(Wire.MessageType.delete, KeysMessage(keys: [sig(entries[0])]).jsonString())
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(a.recorder.items.count, 5, "mine, the three old ones and the newer one: nothing was deleted")
    }

    func testTheNewestEntryOfAnOldStyleHeadIsIgnoredOnAVersion2Connection() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a)
        let newestFirst = Array(try peer.batch(2).reversed())
        let oldStyle = try XCTUnwrap(HistoryHead.make(newestFirst: newestFirst))
        peer.send(Wire.MessageType.historyHead, oldStyle.jsonString())

        // Only its keys count, with no times: both are asked for, newest first.
        wait("two requests") { peer.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(a.recorder.items.isEmpty, "the Newest in it was not taken")
        XCTAssertTrue(a.recorder.receivedEntries.isEmpty)
        let asked = try peer.inbox.messages(ofType: Wire.MessageType.historyRequest).map { try XCTUnwrap(KeysMessage.parse($0.payload)).keys }
        XCTAssertEqual(asked, [[sig(newestFirst[0])], [sig(newestFirst[1])]])
    }

    /// Two version 2 peers that both have something new, in one reconnect: each is
    /// asked for its own convenience item, and each answer may come first. The clipboard
    /// changes once: an item that is not newer than the one just applied only joins the
    /// history. Here W is older than C.
    func testTwoPeersAnsweringAtOnceMakeOneClipboardChange() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(3).reversed())
        let older = try second.sign("older W", at: 1_700_000_000)

        first.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("the first peer is asked twice") { first.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        // The second peer has the same three, and W which the first lacks.
        second.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst + [older], deleted: []).jsonString())
        wait("the second peer is asked for W") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let askedSecond = try second.inbox.messages(ofType: Wire.MessageType.historyRequest).map { try XCTUnwrap(KeysMessage.parse($0.payload)).keys }
        XCTAssertEqual(askedSecond, [[sig(older)]], "only W: the rest is asked of the first peer")
        let open = a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests) }
        XCTAssertEqual(open.count, 3)
        XCTAssertEqual(open.filter(\.convenience).count, 2, "each peer's newest missing item is asked as a convenience item")

        // C arrives, then W: the clipboard hears C only.
        first.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("C reached the clipboard") { a.recorder.receivedEntries.count == 1 }
        second.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([older]))
        wait("W is in") { a.recorder.items.count == 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["item 2"])
        XCTAssertEqual(a.engine.queue.sync { a.engine.buildSnapshot().blocks.count }, 1, "W is older than C: a card by its time, no block")
        XCTAssertEqual(a.engine.queue.sync { a.engine.batchGroups.convenienceID }, HistoryStore.identity(of: newestFirst[0]), "only C is protected")
    }

    /// The other order: W (older) answers first and goes to the clipboard, then C
    /// arrives and is newer, so it goes there too. The newest ends up on it.
    func testTheNewerOfTwoConvenienceItemsEndsUpOnTheClipboardWhicheverAnswersFirst() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(3).reversed())
        let older = try second.sign("older W", at: 1_700_000_000)

        first.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("the first peer is asked twice") { first.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        second.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: [older], deleted: []).jsonString())
        wait("the second peer is asked for W") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 1 }

        second.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([older]))
        wait("W reached the clipboard") { a.recorder.receivedEntries.count == 1 }
        first.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("C reached it too") { a.recorder.receivedEntries.count == 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["older W", "item 2"], "C is newer than W")
    }

    /// The first peer is finished long before the second one's head: C reached the
    /// clipboard moments ago. The second peer is asked for its item all the same,
    /// as a convenience request, and its older item stays off the clipboard.
    func testAHeadRightAfterCReachedTheClipboardIsAskedAsConvenienceButAnOlderItemStaysOff() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(2).reversed())
        let older = try second.sign("older W", at: 1_700_000_000)

        first.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString())
        wait("two requests") { first.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        first.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        first.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[1]]))
        wait("both are in") { a.recorder.items.count == 2 }
        wait("nothing is open") { a.engine.queue.sync { a.engine.peerSyncs.values.allSatisfy { $0.requests.isEmpty } } }

        second.send(Wire.MessageType.historyHead, HistoryHeadV2.make(newestFirst: [older], deleted: []).jsonString())
        wait("W is asked for") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 1 }
        XCTAssertEqual(a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests).filter(\.convenience).count }, 1, "a convenience request: nothing keeps a second one from being sent")
        second.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([older]))
        wait("W is in") { a.recorder.items.count == 3 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["item 1"], "W did not replace C on the clipboard")

        // A later reconnect is a new one: past the 90 seconds an older item goes there again.
        XCTAssertFalse(a.engine.queue.sync { a.engine.shouldApplyConvenience(older) })
        XCTAssertTrue(a.engine.queue.sync { a.engine.shouldApplyConvenience(older, now: Date().addingTimeInterval(SyncEngine.convenienceWindow + 1)) })
    }

    /// The connection that owed C closes: another connection asks for it as a
    /// convenience item. When the closed one had answered C already, the rest is
    /// asked in a plain request.
    func testAClosedConnectionThatHadAnsweredCIsReplacedByAPlainRequest() throws {
        let a = startedNode()
        let first = try connect(a, protocolVersion: Wire.protocolVersion)
        let second = try connect(a, protocolVersion: Wire.protocolVersion)
        waitRegistered(a, count: 2)
        let newestFirst = Array(try first.batch(3).reversed())
        let head = HistoryHeadV2.make(newestFirst: newestFirst, deleted: []).jsonString()

        first.send(Wire.MessageType.historyHead, head)
        wait("the first peer is asked") { first.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 2 }
        second.send(Wire.MessageType.historyHead, head)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // C was answered, the rest is still owed when the first connection dies.
        first.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString([newestFirst[0]]))
        wait("C is in") { a.recorder.items.count == 1 }
        first.link.close()
        wait("the other peer is asked") { second.inbox.messages(ofType: Wire.MessageType.historyRequest).count == 1 }
        let open = a.engine.queue.sync { a.engine.peerSyncs.values.flatMap(\.requests) }
        XCTAssertEqual(open.map(\.convenience), [false], "C is in already: the rest in one plain request")
        let asked = try XCTUnwrap(KeysMessage.parse(second.inbox.messages(ofType: Wire.MessageType.historyRequest)[0].payload)).keys
        XCTAssertEqual(asked, [sig(newestFirst[1]), sig(newestFirst[2])])
    }

    /// A version 1.5 head applied C and its batch never came in time. The batch that
    /// comes after the 90 seconds is still that head's: it makes no new block, gives
    /// no new C and puts nothing on the clipboard.
    func testALateBatchAfterAV15HeadTimedOutStartsNoBlockAndAppliesNothing() throws {
        let a = startedNode()
        let peer = try connect(a, protocolVersion: nil)
        waitRegistered(a)
        let entries = try peer.batch(3, label: "old")
        peer.send(Wire.MessageType.historyHead, try XCTUnwrap(HistoryHead.make(newestFirst: Array(entries.reversed()))).jsonString())
        wait("C reached the clipboard") { a.recorder.receivedEntries.count == 1 }
        XCTAssertEqual(a.engine.queue.sync { a.engine.buildSnapshot().blocks.first?.expectedSize }, 3)

        a.engine.queue.sync { a.engine.expireHistoryRequests(now: Date().addingTimeInterval(Wire.requestTimeout + 1)) }
        XCTAssertNil(a.engine.queue.sync { a.engine.buildSnapshot().blocks.first?.expectedSize }, "the stack stopped waiting")
        let frontID = HistoryStore.identity(of: entries[2])
        XCTAssertEqual(a.engine.queue.sync { a.engine.batchGroups.convenienceID }, frontID)

        peer.send(Wire.MessageType.historyBatch, ClipboardEntry.listJSONString(entries))
        wait("the late batch is in") { a.recorder.items.count == 3 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(a.recorder.receivedEntries.map(\.0.content), ["old 2"], "the clipboard heard the head's item only")
        let snap = a.engine.queue.sync { a.engine.buildSnapshot() }
        XCTAssertEqual(snap.blocks.count, 1, "no new block")
        XCTAssertEqual(snap.blocks.first?.memberIDs, [frontID])
        XCTAssertEqual(a.engine.queue.sync { a.engine.batchGroups.convenienceID }, frontID, "C is still the head's")
    }

    private final class LogBox {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ line: String) { lock.lock(); all.append(line); lock.unlock() }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return all }
    }

    /// Two real engines, both version 2: the second connection asks for the one
    /// item that is missing, learns of a deletion made while it was away, and the
    /// clipboard hears one item per reconnect.
    func testAVersion2PairAsksOnlyForWhatIsMissingAndLearnsOfDeletionsMadeWhileAway() throws {
        let box = LogBox()
        let (a, b) = makePair(configureB: { $0.logSink = { box.add($0) } })
        setPasscode(a, "pw")
        setPasscode(b, "pw")
        a.engine.enterForeground()
        a.engine.sendText("x")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("y")
        Thread.sleep(forTimeInterval: 0.05)
        a.engine.sendText("z")
        wait("A has three") { a.recorder.items.count == 3 }

        b.engine.enterForeground()
        wait("connected") { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        wait("B has all three") { b.recorder.items.count == 3 }
        func asks() -> [String] { box.lines.filter { $0.hasPrefix("asked ") } }
        XCTAssertTrue(asks().first?.hasSuffix("for 3 item(s)") == true, "\(asks())")
        let askedBefore = asks().count

        // B goes away. A gets a new item and deletes x.
        let down = expectation(description: "B backgrounded")
        b.engine.enterBackground(grace: 0) { down.fulfill() }
        wait(for: [down], timeout: 10)
        wait("A lost B") { a.recorder.connectedCount == 0 }
        a.engine.sendText("w")
        wait("A has four") { a.recorder.items.count == 4 }
        let x = try XCTUnwrap(a.recorder.items.first { $0.entry.content == "x" })
        a.engine.deleteItem(id: x.id)
        wait("A has three left") { a.recorder.items.count == 3 }

        b.engine.enterForeground()
        wait("reconnected", timeout: 30) { a.recorder.connectedCount == 1 && b.recorder.connectedCount == 1 }
        wait("B has w and lost x") { Set(b.recorder.items.map(\.entry.content)) == ["y", "z", "w"] }
        wait("B asked again") { asks().count > askedBefore }
        XCTAssertTrue(asks().dropFirst(askedBefore).allSatisfy { $0.hasSuffix("for 1 item(s)") }, "only w was missing: \(asks())")
        XCTAssertEqual(b.recorder.receivedEntries.map(\.0.content), ["z", "w"], "one item per reconnect on the clipboard")
        XCTAssertTrue(DeletedStore(directory: b.dir).contains(x.entry), "the deletion made while away is remembered")
    }
}

/// A replayer's socket: writes a handshake line, then sends back every line
/// it's sent after the acceptor's handshake - all it can do with lines under
/// a key it doesn't hold.
private final class Reflector {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "test.reflector")
    private let lock = NSLock()
    private var buffer = Data()
    private var sawHandshake = false
    private var echoCount = 0
    private var ended = false

    var echoed: Int { lock.lock(); defer { lock.unlock() }; return echoCount }
    /// The far side hung up.
    var closed: Bool { lock.lock(); defer { lock.unlock() }; return ended }

    init(port: UInt16, handshake: String) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.connection.send(content: Data((handshake + "\n").utf8), completion: .contentProcessed { _ in })
                self.receive()
            case .failed, .cancelled:
                self.markEnded()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func close() { connection.cancel() }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                let next = self.buffer.index(after: newline)
                let line = Data(self.buffer[..<next])
                self.buffer = Data(self.buffer[next...])
                if self.sawHandshake {
                    self.lock.lock(); self.echoCount += 1; self.lock.unlock()
                    self.connection.send(content: line, completion: .contentProcessed { _ in })
                } else {
                    self.sawHandshake = true
                }
            }
            if isComplete || error != nil { self.markEnded() } else { self.receive() }
        }
    }

    private func markEnded() {
        lock.lock(); ended = true; lock.unlock()
    }
}

/// Signs as `identity`, but spells its id as given: the same key, written
/// another way.
private final class RespeltIdentity: IdentitySigner {
    private let identity: IdentitySigner
    let publicKeyBase64: String

    init(_ identity: IdentitySigner, as spelling: String) {
        self.identity = identity
        self.publicKeyBase64 = spelling
    }

    func sign(_ data: Data) throws -> Data {
        try identity.sign(data)
    }
}
