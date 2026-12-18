import CryptoKit
import Foundation
import Network

/// Keychain-style storage for the few secrets the engine keeps (the passcode
/// key). The app backs it with the Keychain; tests use `MemorySecretStore`.
public protocol SecretStore: AnyObject {
    func data(for key: String) -> Data?
    func set(_ data: Data?, for key: String)
    /// Whether a secret is stored, even one that can't be read right now.
    func presence(for key: String) -> SecretPresence
}

/// What a store can tell about a secret: `unknown` when it can't say right
/// now (the Keychain before the first unlock, or any other failure).
public enum SecretPresence {
    case present, absent, unknown
}

public extension SecretStore {
    /// A store that can always read what it holds.
    func presence(for key: String) -> SecretPresence {
        data(for: key) == nil ? .absent : .present
    }
}

public final class MemorySecretStore: SecretStore {
    private var values: [String: Data] = [:]
    private let lock = NSLock()
    public init() {}
    public func data(for key: String) -> Data? { lock.lock(); defer { lock.unlock() }; return values[key] }
    public func set(_ data: Data?, for key: String) { lock.lock(); values[key] = data; lock.unlock() }
}

/// Everything the engine reports back. Always called on the main queue.
public protocol SyncEngineDelegate: AnyObject {
    func syncEngine(_ engine: SyncEngine, didUpdate snapshot: EngineSnapshot)
    /// A genuinely new item from a peer that belongs on this device's
    /// clipboard (subject to the user's auto-apply setting). File entries are
    /// delivered only once their bytes are here, with `fileURL` pointing at them.
    func syncEngine(_ engine: SyncEngine, didReceive entry: ClipboardEntry, fileURL: URL?)
    /// A short user-facing message (a toast).
    func syncEngine(_ engine: SyncEngine, notice: String)
    /// Items copied together on a peer (see EntryBatch), every one of them
    /// ready (files with their bytes), in the order they were copied: they
    /// belong on the clipboard in ONE write. Always two or more.
    func syncEngine(_ engine: SyncEngine, didReceiveGroup members: [ReceivedMember])
}

public extension SyncEngineDelegate {
    /// A delegate that writes one item at a time gets the last one, which is
    /// what one-by-one writes left on the clipboard before.
    func syncEngine(_ engine: SyncEngine, didReceiveGroup members: [ReceivedMember]) {
        guard let last = members.last else { return }
        syncEngine(engine, didReceive: last.entry, fileURL: last.fileURL)
    }
}

public struct EngineConfig {
    public var storageDirectory: URL
    /// Our TCP listener. 49000 on every platform.
    public var listenPort: UInt16 = Wire.port
    /// Our UDP beacon socket.
    public var discoveryPort: UInt16 = Wire.port
    /// Where peers listen: destination for unicast beacons and for dials to
    /// stored or typed addresses (a beacon carries its own TCP port).
    public var peerPort: UInt16 = Wire.port
    public var peerDiscoveryPort: UInt16 = Wire.port
    /// Try 255.255.255.255 beacons. Works only with Apple's multicast
    /// entitlement; without it the engine notices and stops trying.
    public var enableBroadcast = true
    /// Unicast beacon + TCP identity sweeps of the Wi-Fi /24, the fallback
    /// that makes discovery work without broadcast.
    public var enableSweeps = true
    /// Extra unicast beacon targets (tests use 127.0.0.1).
    public var extraBeaconTargets: [String] = []
    public var maxLineBytes = 192 * 1024 * 1024
    /// For short-lived senders (the Share extension): ignore incoming history
    /// batches and file bytes, and never ask for any - they would only cost
    /// memory the extension doesn't have - while still sending, streaming
    /// our own files, and answering file requests. Use a small
    /// `maxLineBytes` with it; oversized lines are skipped without being
    /// buffered.
    public var sendOnly = false
    /// Let an untrusted device that dials us finish the handshake as a
    /// pairing request - held, with the user asked. Off for the Share
    /// extension: it has no UI to ask in.
    public var acceptPairingRequests = true
    /// At most `requestBudget` requests out of the blue per
    /// `requestBudgetWindow`: a flood is dropped without a prompt.
    public var requestBudget = 6
    public var requestBudgetWindow: TimeInterval = 10 * 60
    /// Mirrors every log line (e.g. to os.Logger).
    public var logSink: ((String) -> Void)?

    public init(storageDirectory: URL) {
        self.storageDirectory = storageDirectory
    }
}

/// The ClipLink node: discovery, the listener, peer links, history, file
/// transfer and pairing. The iOS counterpart of ClipLinkEngine.kt +
/// SyncManager.kt and of Program.cs' daemon loop.
///
/// All mutable state is confined to `queue`. Public methods may be called
/// from any thread; they hop onto the queue.
public final class SyncEngine {
    public let config: EngineConfig
    public weak var delegate: SyncEngineDelegate?
    public let ownId: String
    /// Our key itself, for spotting a re-spelt copy of `ownId`.
    let ownKey: Data?

    let queue = DispatchQueue(label: "cliplink.engine", qos: .userInitiated)
    let identity: IdentitySigner
    let secrets: SecretStore
    let trust: TrustStore
    /// Devices the user blocked (see BlockStore).
    let blocks: BlockStore
    public let files: FileStore
    let history: HistoryStore
    /// Items deleted or cleared here: never taken back from a peer.
    let deleted: DeletedStore
    /// Per older peer that keeps 25 items, the floor of the heads it is sent
    /// (see LegacyHistory).
    let floors: HistoryFloorStore
    let settingsFile: JSONFile

    // Networking
    var running = false
    var udp: UDPSocket?
    var server: TCPServer?
    var serverRetries = 0
    var tickTimer: DispatchSourceTimer?
    var reconnectTimer: DispatchSourceTimer?
    var pathMonitor: NWPathMonitor?
    var lastPathKey = ""
    var links: [String: PeerLink] = [:]
    var connectingTo: Set<String> = []
    var inboundFrom: [String: Int] = [:]
    var sightings: [String: Sighting] = [:]
    /// Trusted peers that are supposed to dial US (their id is the larger
    /// one, see DeviceOrder), and since when we've been waiting.
    var awaitingInbound: [String: Date] = [:]
    var nextOverrideDial: [String: Date] = [:]
    var backoff: [String: Backoff] = [:]
    /// When a stranger's handshake was last refused here (see beaconTargets).
    var refusedAt: [String: Date] = [:]
    var status = NetworkStatus()
    var lastUDPSweep = Date.distantPast
    var lastTCPSweep = Date.distantPast
    var tcpSweepInFlight = false
    var wantsTCPSweep = false
    var broadcastRetryAt = Date.distantPast
    var foregroundAt = Date()

    // Pairing & trust
    /// The device a scanned code named, while no address is known to dial.
    var pairingTargetKey: String?
    /// Everyone asking to pair, oldest first (see maxPendingRequests).
    var pendingRequests: [PendingPairing] = []
    /// Devices whose pairing requests are held back for a while - see `RequestQuiet`.
    var requestQuiet = RequestQuiet()
    /// Trusted devices that should have dialled this one and have not - see `DialFallback`.
    var dialFallback = DialFallback()
    /// The request the user is looking at (the oldest).
    var pending: PendingPairing? { pendingRequests.first }
    /// When requests out of the blue were last let through, for the budget.
    var requestTimes: [Date] = []
    /// The stored passcode key, kept while Auto connect is off (see
    /// SyncEngine+AutoConnect: read `activePassphraseKey` to act on it).
    var passphraseKey: Data?
    var cachedProof: String?
    /// The user's Auto connect setting (engine_settings.json "auto_connect").
    var autoConnect = false
    /// Whether `autoConnect` may be saved: false while the first-run answer
    /// is unknown (see settleAutoConnect).
    var autoConnectSettled = true
    var tailscaleIP = ""
    var nicknames: [String: String] = [:]
    /// The user's "Device name" setting; "" means use `systemDeviceName`.
    var deviceNameOverride = ""
    /// The OS default name. Only the app can read it (UIKit, main actor): it
    /// stores it here, in the shared settings file, for the Share extension
    /// and background rounds.
    var systemDeviceName = ""

    // Sync & files
    var incoming: [String: IncomingTransfer] = [:]
    var pendingFiles: [String: PendingFile] = [:]
    /// Streams to peers, running or queued (see streamFile).
    var streaming: Set<String> = []
    var streamsRunning: [ObjectIdentifier: Int] = [:]
    var streamsQueued: [ObjectIdentifier: [OutgoingStream]] = [:]
    var requestedAt: [String: Date] = [:]
    /// Files we're waiting on whose stream went by unreceived, and when to
    /// ask for each again (see handleFileChunk, retryStalledFiles).
    var skippedStreams: [String: Date] = [:]
    /// How often each file we're waiting on was asked for again with no
    /// stream of it seen since (see retryStalledFiles).
    var unansweredRetries: [String: Int] = [:]
    /// Hashes whose completed download is being hash-checked right now.
    var verifying: Set<String> = []
    /// Files we're waiting on that don't fit in the free space (or whose
    /// bytes couldn't be written): not asked for, and their streams go by,
    /// until the app comes back to the foreground or a new link comes up -
    /// otherwise the whole file was streamed again and again for nothing.
    /// Shown on the card.
    var needsSpace: Set<String> = []
    /// For each file we're waiting on, the peers whose copy failed the hash
    /// check, and how often: one that failed `maxBadCopies` times isn't asked
    /// for it again until it connects anew (its copy is corrupt).
    var badCopies: [String: [String: Int]] = [:]
    /// Free space reported to `hasRoom` instead of the volume's (tests).
    var capacityOverride: Int64?
    /// What arrived since the app started, and which entries came in together in
    /// one history batch or sync (memory only; see BatchGroupTracker). Pruned
    /// against history whenever a snapshot is built.
    var batchGroups = BatchGroupTracker()
    /// Live items copied together, collected until the whole group can go on
    /// the clipboard at once (see SyncEngine+ReceivedBatches). Memory only.
    var receivedBatches = ReceivedBatches()
    /// Each version 2 connection's requests in flight and last head (see
    /// SyncEngine+HistorySync).
    var peerSyncs: [ObjectIdentifier: PeerSync] = [:]
    /// Keys asked for from some connection and not answered yet: no other
    /// connection is asked for them meanwhile.
    var pendingKeys: [String: ObjectIdentifier] = [:]
    /// Connections whose version 1.5 history_head put its newest entry on the
    /// clipboard, and when: the history_batch behind it puts nothing there, and
    /// its stack stops waiting for that batch after `Wire.requestTimeout`. The
    /// entry stays after that: a batch that comes later still belongs to the head
    /// (it must not put anything on the clipboard nor start a block). It goes
    /// with the next head of the connection, or with the connection.
    var headApplied: [ObjectIdentifier: Date] = [:]
    /// The convenience item that last went to the clipboard (its time and when),
    /// for the whole engine: a second one that is not newer and comes within 90
    /// seconds stays off it (see `shouldApplyConvenience`). Memory only.
    var lastConvenience: AppliedConvenience?
    /// Each history entry's content print (ContentPrint.key), by identity: a
    /// picture's means decoding megabytes, and the list asks on every snapshot.
    /// Memory only, pruned with the snapshot.
    var contentKeys: [String: String?] = [:]
    /// What the list shows of each history entry that never changes (see
    /// EntryFacts), by identity: worked out on every snapshot it re-ran
    /// regexes over whole texts and re-parsed every timestamp. Memory only,
    /// pruned with the snapshot.
    var entryFacts: [String: EntryFacts] = [:]
    /// The pairing payload's JSON, with what it was made from: a snapshot only
    /// serialises it again when that changed.
    var pairingPayloadCache: (info: PairingInfo, json: String)?
    /// The entries this process signed and stored itself: all a short-lived
    /// sender (the Share extension) sends a version 1 peer as its history
    /// (see sendHistoryBatch). Memory only.
    var storedHere: Set<String> = []
    /// How often the user changed the clipboard (copied elsewhere, or tapped
    /// Copy here), as the app last reported it, and how many entries were
    /// meant for the clipboard so far: a file that goes there once its bytes
    /// are here does not if either moved on meanwhile (see PendingFile).
    var clipboardGeneration = 0
    var lastApplySerial = 0

    /// Bumped by every foreground/background transition: a teardown still
    /// waiting out its grace period checks it and stands down if the app came
    /// back in the meantime.
    var lifecycleGeneration = 0

    // Background refresh
    var backgroundSession: UUID?
    var backgroundReceived: [ClipboardEntry] = []

    // UI
    var logLines: [LogLine] = []
    var publishScheduled = false
    var sweeping = false

    static let passphraseSecretKey = "passphrase_key"

    public init(config: EngineConfig, identity: IdentitySigner, secrets: SecretStore) {
        self.config = config
        self.identity = identity
        self.secrets = secrets
        self.ownId = identity.publicKeyBase64
        self.ownKey = WireSignature.canonicalPublicKey(identity.publicKeyBase64)
        try? FileManager.default.createDirectory(at: config.storageDirectory, withIntermediateDirectories: true)
        trust = TrustStore(directory: config.storageDirectory)
        blocks = BlockStore(directory: config.storageDirectory)
        files = FileStore(directory: config.storageDirectory)
        history = HistoryStore(directory: config.storageDirectory, fileStore: files)
        deleted = DeletedStore(directory: config.storageDirectory)
        floors = HistoryFloorStore(directory: config.storageDirectory)
        settingsFile = JSONFile(url: config.storageDirectory.appendingPathComponent("engine_settings.json"))
        let settings = settingsFile.read() as? [String: Any] ?? [:]
        tailscaleIP = settings["tailscale_ip"] as? String ?? ""
        nicknames = settings["nicknames"] as? [String: String] ?? [:]
        deviceNameOverride = settings["device_name"] as? String ?? ""
        systemDeviceName = settings["system_device_name"] as? String ?? ""
        passphraseKey = secrets.data(for: Self.passphraseSecretKey)
        cachedProof = passphraseKey.map { PassphraseAuth.proof(key: $0, deviceId: ownId) }
        // The first run of a build with Auto connect writes down what it chose,
        // so a passcode set or cleared later does not change the answer - but
        // only a definite answer: one that rests on a passcode the Keychain
        // could not read right now would turn it off for good.
        if let saved = settings[Self.autoConnectSetting] as? Bool {
            autoConnect = saved
        } else {
            settleAutoConnect()
            if !config.sendOnly && autoConnectSettled { saveSettings() }
        }
        // Human-named copies of files that left the history before builds that
        // drop them with their blob (HistoryStore.releaseBlobIfUnreferenced).
        // The app's node only: the Share extension leaves the store to it.
        if !config.sendOnly {
            files.removeExports(keeping: referencedFileKeys())
            // Picture files no saved history names (a process died between
            // the two writes), and the big pictures an older build kept in
            // history.json, which go to files of their own - on the queue, not
            // in the app's launch.
            files.removeInline(keeping: history.inlineHashes, olderThan: 10 * 60)
            queue.async { [history] in history.moveBigPicturesOut() }
        }
        observeExternalChanges()
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
    }

    // MARK: - Cross-process handoff
    //
    // The app and its Share extension share storage and identity. When the
    // app's node is already up (e.g. side by side on iPad), the extension
    // must not start a second node with the same device ID: it records the
    // item in the shared history and pings the app, whose live node sends it.

    static let externalChangeNotification = "io.uaena.ClipLink.historyChanged"
    static let liveMarkerName = "node.alive"

    /// True when another process's node refreshed its marker in the last few
    /// seconds (it does so every beacon tick while fully up).
    public static func anotherNodeIsLive(in directory: URL) -> Bool {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(liveMarkerName), encoding: .utf8) else { return false }
        let parts = text.split(separator: " ")
        guard parts.count == 2, let pid = Int32(parts[0]), let stamp = Double(parts[1]) else { return false }
        return pid != getpid() && Date().timeIntervalSince1970 - stamp < 6
    }

    /// Tells a live node in another process that history changed on disk.
    public static func announceExternalChange() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(externalChangeNotification as CFString), nil, nil, true)
    }

    func touchLiveMarker() {
        let text = "\(getpid()) \(Date().timeIntervalSince1970)"
        try? text.write(to: config.storageDirectory.appendingPathComponent(Self.liveMarkerName), atomically: true, encoding: .utf8)
    }

    func clearLiveMarker() {
        let url = config.storageDirectory.appendingPathComponent(Self.liveMarkerName)
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.hasPrefix("\(getpid()) ") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func observeExternalChanges() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, { _, observer, _, _, _ in
            guard let observer else { return }
            Unmanaged<SyncEngine>.fromOpaque(observer).takeUnretainedValue().externalChange()
        }, Self.externalChangeNotification as CFString, nil, .deliverImmediately)
    }

    /// Another process added items (the Share extension, while this node is
    /// live): pick them up and send our own new ones to everyone connected.
    func externalChange() {
        queue.async { [self] in
            guard running, tickTimer != nil else { return }
            reloadAndSendNewOwnEntries()
        }
    }

    /// Reloads what the other process may have written and sends the entries
    /// of our own that came with it to every link that is up: a link carries
    /// a head (or history) only when it starts, so without this a peer that
    /// stayed connected would not see them until it reconnects.
    func reloadAndSendNewOwnEntries() {
        let known = Set(history.entries.map(HistoryStore.identity(of:)))
        reloadFromDisk()
        let added = history.entries.filter { !known.contains(HistoryStore.identity(of: $0)) }
        for entry in added.sorted(by: { DotNetTimestamp.isEarlier($0.timestamp, than: $1.timestamp) }) where entry.deviceId == ownId {
            // A big picture comes back from its own file: it goes inline.
            guard let full = history.withContent(entry) else { continue }
            batchGroups.registerLive(HistoryStore.identity(of: entry))
            let json = Envelope(type: Wire.MessageType.entry, payload: full.jsonString()).jsonString()
            for link in links.values where link.mayOffer(entry) { link.send(json) }
            if entry.type == Wire.EntryType.file, let payload = FilePayload.parse(entry.content), files.exists(payload.fileHash) {
                for link in links.values { streamFile(hash: payload.fileHash, to: link) }
            }
            log("sent \(entry.type) shared from another app to \(links.count) peer(s)")
        }
    }

    // MARK: - Lifecycle

    /// Brings the node up (idempotent) and kicks an immediate discovery round:
    /// beacons, a stored-address reconnect pass and, when needed, sweeps. Call
    /// whenever the app becomes active.
    public func enterForeground() {
        queue.async { [self] in
            // The user opened the app mid background-refresh: keep everything
            // up and let the refresh round end without tearing down.
            backgroundSession = nil
            // Supersedes any background teardown still in its grace period.
            lifecycleGeneration += 1
            if !running {
                reloadFromDisk()
                startNetworking()
            } else if tickTimer == nil || reconnectTimer == nil {
                // Came back during the grace period: sockets and timers were
                // already stopped, the links are still up. The Share extension
                // may have stored items meanwhile without handing them over
                // (no live marker): they go over those links now.
                reloadAndSendNewOwnEntries()
                startTimers()
            }
            // The user may have freed space meanwhile.
            retryFilesThatNeededSpace()
            foregroundAt = Date()
            kick(reason: "foreground")
            schedulePublish()
        }
    }

    /// Tears the node down for suspension: iOS defuncts a suspended app's
    /// sockets, and closing them now lets peers drop us at once instead of
    /// waiting out their heartbeat. In-flight file transfers get up to
    /// `grace` seconds first (the app holds a background task meanwhile).
    public func enterBackground(grace: TimeInterval = 25, completion: (() -> Void)? = nil) {
        queue.async { [self] in
            lifecycleGeneration += 1
            let generation = lifecycleGeneration
            stopNetworking()
            rejectPendingLocked()
            waitForTransfers(deadline: Date().addingTimeInterval(grace), generation: generation) { [self] superseded in
                if !superseded {
                    // Sockets may have been reopened meanwhile (path change,
                    // listener retry): close everything again, for good.
                    stopNetworking()
                    shutdownLinks()
                    running = false
                    status.running = false
                    schedulePublish()
                }
                DispatchQueue.main.async { completion?() }
            }
        }
    }

    /// One bounded sync round while the app is in the background (driven by a
    /// BGAppRefreshTask / BGProcessingTask): bring the node up, reach trusted
    /// peers (beacons, reconnects, sweeps), let their history batches and any
    /// pending file transfers land, then tear everything down again. The other
    /// mobile ports can't do this at all - HarmonyOS and Android only sync
    /// while open (or under a foreground service).
    ///
    /// Completion (main queue) gets the peer items that arrived, newest first.
    public func runBackgroundSync(budget: TimeInterval, completion: @escaping ([ClipboardEntry]) -> Void) {
        queue.async { [self] in
            guard !running || backgroundSession != nil else {
                // Already up because the app is in the foreground: nothing to do.
                DispatchQueue.main.async { completion([]) }
                return
            }
            let session = UUID()
            backgroundSession = session
            backgroundReceived = []
            if !running {
                reloadFromDisk()
                startNetworking()
            }
            foregroundAt = Date()
            log("background refresh started")
            kick(reason: "background")
            let started = Date()
            let deadline = started.addingTimeInterval(max(5, budget))

            func finish(tearDown: Bool) {
                let received = backgroundReceived.sorted { DotNetTimestamp.isEarlier($1.timestamp, than: $0.timestamp) }
                backgroundReceived = []
                if tearDown {
                    backgroundSession = nil
                    stopNetworking()
                    rejectPendingLocked()
                    shutdownLinks()
                    running = false
                    status.running = false
                    log("background refresh finished: \(received.count) new item(s)")
                }
                schedulePublish()
                DispatchQueue.main.async { completion(received) }
            }

            func poll() {
                guard backgroundSession == session else {
                    // Foregrounded (keep running) or torn down by the expiration
                    // handler (already stopped).
                    return finish(tearDown: false)
                }
                guard running else { return finish(tearDown: false) }
                let now = Date()
                let elapsed = now.timeIntervalSince(started)
                // An expired marker waits for nothing the round should wait for.
                let asking = peerSyncs.values.contains { $0.hasOpenRequests }
                let busy = !connectingTo.isEmpty || !incoming.isEmpty || !streaming.isEmpty || tcpSweepInFlight || asking
                let everyoneHere = trust.all.allSatisfy { links[$0.publicKey] != nil || $0.publicKey == ownId }
                let settled = elapsed >= 6 && !busy && pendingFiles.isEmpty && (everyoneHere || elapsed >= 14)
                if now >= deadline || settled { return finish(tearDown: true) }
                queue.asyncAfter(deadline: .now() + 0.5) { poll() }
            }
            queue.asyncAfter(deadline: .now() + 1) { poll() }
        }
    }

    public func shutdown() {
        queue.async { [self] in
            lifecycleGeneration += 1
            stopNetworking()
            pathMonitor?.cancel()
            pathMonitor = nil
            rejectPendingLocked()
            shutdownLinks()
            running = false
            status = NetworkStatus()
            schedulePublish()
        }
    }

    /// Fresh sweeps and a reconnect pass now (pull-to-refresh).
    public func refreshNetwork() {
        queue.async { [self] in
            guard running, tickTimer != nil else { return }
            lastUDPSweep = .distantPast
            udpSweep(force: true)
            reconnectPass()
            tcpSweep(force: true, reason: "refresh")
        }
    }

    /// Another process (the Share extension) shares this storage and may have
    /// added history, trust or a passcode while this one was suspended.
    func reloadFromDisk() {
        trust.reload()
        blocks.reload()
        history.reload()
        deleted.reload()
        floors.reload()
        let settings = settingsFile.read() as? [String: Any] ?? [:]
        tailscaleIP = settings["tailscale_ip"] as? String ?? tailscaleIP
        nicknames = settings["nicknames"] as? [String: String] ?? nicknames
        deviceNameOverride = settings["device_name"] as? String ?? deviceNameOverride
        systemDeviceName = settings["system_device_name"] as? String ?? systemDeviceName
        passphraseKey = secrets.data(for: Self.passphraseSecretKey)
        cachedProof = passphraseKey.map { PassphraseAuth.proof(key: $0, deviceId: ownId) }
        if let saved = settings[Self.autoConnectSetting] as? Bool {
            autoConnect = saved
            autoConnectSettled = true
        } else if !autoConnectSettled {
            // The passcode may be readable now: the first-run answer, at last.
            settleAutoConnect()
            if !config.sendOnly && autoConnectSettled { saveSettings() }
        }
        schedulePublish()
    }

    /// Quiesces the engine for a short-lived process (the Share extension):
    /// everything stops once in-flight file streams finish or `grace` passes.
    public func finish(grace: TimeInterval, completion: @escaping () -> Void) {
        enterBackground(grace: grace, completion: completion)
    }

    /// Snapshot on demand, delivered on the main queue.
    public func currentSnapshot(_ completion: @escaping (EngineSnapshot) -> Void) {
        queue.async { [self] in
            let snapshot = buildSnapshot()
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    /// Polls until transfers finish or the deadline passes; `then(true)` as
    /// soon as a newer lifecycle transition supersedes this wait.
    private func waitForTransfers(deadline: Date, generation: Int, then: @escaping (Bool) -> Void) {
        if generation != lifecycleGeneration {
            then(true)
            return
        }
        if (streaming.isEmpty && incoming.isEmpty) || Date() >= deadline {
            then(false)
            return
        }
        queue.asyncAfter(deadline: .now() + 0.5) { [self] in waitForTransfers(deadline: deadline, generation: generation, then: then) }
    }

    private func shutdownLinks() {
        for link in links.values { link.close() }
        links.removeAll()
        connectingTo.removeAll()
        inboundFrom.removeAll()
        awaitingInbound.removeAll()
        peerSyncs.removeAll()
        pendingKeys.removeAll()
        headApplied.removeAll()
        lastConvenience = nil
        for transfer in incoming.values { transfer.abort() }
        incoming.removeAll()
        skippedStreams.removeAll()
        unansweredRetries.removeAll()
    }

    /// Timers, UDP and the listener - everything except live links.
    func stopNetworking() {
        clearLiveMarker()
        stopTimers()
        udp?.close()
        udp = nil
        server?.stop()
        server = nil
        status.listening = false
    }

    func stopTimers() {
        tickTimer?.cancel()
        tickTimer = nil
        reconnectTimer?.cancel()
        reconnectTimer = nil
    }

    // MARK: - Pairing & trust API

    /// The pairing screen opened: somebody is expecting requests, so no device
    /// stays held back (see `RequestQuiet`).
    public func liftRequestQuiet() {
        queue.async { [self] in requestQuiet.clear() }
    }

    /// The pairing screen closed, or the app left the foreground: stop looking
    /// for the device a scanned code named.
    public func cancelPairingSearch() {
        queue.async { [self] in pairingTargetKey = nil }
    }

    /// Trusts the request the prompt is showing (the oldest) and puts its
    /// connection to work.
    public func acceptPairing() {
        queue.async { [self] in
            guard let first = pendingRequests.first else { return }
            acceptLocked(first.link.peerDeviceId)
        }
    }

    public func acceptPairing(deviceId: String) {
        queue.async { [self] in acceptLocked(deviceId) }
    }

    private func acceptLocked(_ id: String) {
        guard !blocks.isBlocked(id), let index = pendingRequests.firstIndex(where: { $0.link.peerDeviceId == id }) else { return }
        let request = pendingRequests.remove(at: index)
        if request.link.isClosed {
            notice(String(localized: "Pairing cancelled on the other device."))
            schedulePublish()
            return
        }
        // Nameless for now: register stores the handshake's name once this
        // link decrypts a line (the sighting's may be a beacon's).
        trust.trust(id, address: request.address)
        log("paired: \(DeviceLabel.short(id))")
        register(request.link, acceptedByUser: true)
        notice(String(localized: "Paired with \(displayName(for: id))."))
        schedulePublish()
    }

    /// "Ignore": closes the oldest request. Not a block, but the device is held
    /// back for a while (RequestQuiet.afterIgnored; opening the pairing sheet,
    /// pairing or trusting it lifts that) before it may ask again (Block is the
    /// way to stop it).
    public func rejectPairing() {
        queue.async { [self] in
            guard let first = pendingRequests.first else { return }
            ignoreLocked(first.link.peerDeviceId)
        }
    }

    public func ignorePairing(deviceId: String) {
        queue.async { [self] in ignoreLocked(deviceId) }
    }

    private func ignoreLocked(_ id: String) {
        guard let index = pendingRequests.firstIndex(where: { $0.link.peerDeviceId == id }) else { return }
        let request = pendingRequests.remove(at: index)
        // Quiet for a while: the device still trusting this one redials, and each
        // connection would be a new request. (Nothing can be sent on a link held
        // for a request, so it is only closed.)
        requestQuiet.quiet(id, for: RequestQuiet.afterIgnored)
        request.link.close()
        log("ignored pairing request from \(DeviceLabel.short(id))")
        schedulePublish()
    }

    /// Closes every waiting request: the app going to the background - not the
    /// user's decision.
    func rejectPendingLocked() {
        let waiting = pendingRequests
        pendingRequests.removeAll()
        waiting.forEach { $0.link.close() }
    }

    static let maxPendingRequests = 3

    /// May an untrusted device that dials us become a request right now?
    var acceptsRequests: Bool {
        guard config.acceptPairingRequests, !config.sendOnly, pendingRequests.count < Self.maxPendingRequests else { return false }
        let cutoff = Date().addingTimeInterval(-config.requestBudgetWindow)
        requestTimes.removeAll { $0 < cutoff }
        return requestTimes.count < config.requestBudget
    }

    // MARK: - Blocking

    /// Blocks a device: untrusts it, closes whatever is open with it, and
    /// from now on refuses its handshakes and requests (a matching passcode
    /// included), never dials it and no longer beacons to it. Local only.
    public func blockDevice(_ deviceId: String) {
        queue.async { [self] in
            guard !isOwnIdentity(deviceId) else { return }
            blocks.block(deviceId, name: peerName(for: deviceId))
            trust.untrust(deviceId)
            floors.drop(deviceId)
            if let link = links.removeValue(forKey: deviceId) { link.close() }
            for request in pendingRequests where request.link.peerDeviceId == deviceId { request.link.close() }
            pendingRequests.removeAll { $0.link.peerDeviceId == deviceId }
            backoff[deviceId] = nil
            awaitingInbound[deviceId] = nil
            log("blocked \(DeviceLabel.short(deviceId))")
            schedulePublish()
        }
    }

    /// Lets a blocked device ask again. Does not trust it.
    public func unblockDevice(_ deviceId: String) {
        queue.async { [self] in
            blocks.unblock(deviceId)
            log("unblocked \(DeviceLabel.short(deviceId))")
            schedulePublish()
        }
    }

    /// Dials a scanned QR payload or a typed address/pairing text. Never writes
    /// trust by itself: the handshake and the accept prompts on both devices
    /// decide. Completion runs on the main queue.
    public func pair(with raw: String, completion: @escaping (PairOutcome) -> Void) {
        queue.async { [self] in
            // The user asked to pair: nothing is held back from this.
            requestQuiet.clear()
            pairLocked(raw) { outcome in DispatchQueue.main.async { completion(outcome) } }
        }
    }

    /// The Devices tab's "Trust" on a discovered device: trusts it here and
    /// dials it, ignoring the tie-breaker (like Android/HarmonyOS). The other
    /// side still decides for itself. Its name is stored once a connection to
    /// it decrypts a line; until then the beacon's is shown but not stored.
    /// `address` is where a request came from, for a request whose connection
    /// is already gone (a notification's Trust action, long after).
    public func trustDevice(_ deviceId: String, address: String? = nil) {
        queue.async { [self] in
            // Never this device itself (PeerLink refuses our own handshake too),
            // and never a device the user blocked.
            guard !isOwnIdentity(deviceId), !blocks.isBlocked(deviceId) else { return }
            requestQuiet.release(deviceId) // the user asked for it
            // A live request from it: accept THAT, so its connection is used.
            if pendingRequests.contains(where: { $0.link.peerDeviceId == deviceId }) {
                acceptLocked(deviceId)
                return
            }
            let address = addressCandidates(for: deviceId).first ?? address
            trust.trust(deviceId, address: address)
            log("trusted \(DeviceLabel.short(deviceId))")
            schedulePublish()
            if let address, links[deviceId] == nil {
                dial(deviceId: deviceId, candidates: [address], ignoreTieBreaker: true) { _ in }
            }
        }
    }

    /// Untrusts and - unlike Android/HarmonyOS, like Windows - closes any live
    /// link, so nothing more flows either way.
    public func untrustDevice(_ deviceId: String) {
        queue.async { [self] in
            trust.untrust(deviceId)
            floors.drop(deviceId)
            // Still trusted at the other end, it redials, and each connection used to
            // be a new request here: quiet for a while (see RequestQuiet).
            // A device that is not connected cannot be told now, and a link held for a
            // request cannot send, so nothing is remembered for it here (see RequestQuiet).
            if let link = links.removeValue(forKey: deviceId) { unpairAndClose(link) }
            backoff[deviceId] = nil
            awaitingInbound[deviceId] = nil
            log("untrusted \(DeviceLabel.short(deviceId))")
            schedulePublish()
        }
    }

    /// Tells the peer it is no longer trusted here, then closes the link: it drops
    /// this device too and stops redialling (`handleMessage`). Best effort - a peer
    /// that is gone, or a build that does not know the message, is left to
    /// `RequestQuiet`.
    func unpairAndClose(_ link: PeerLink) {
        link.send(Envelope(type: Wire.MessageType.unpair, payload: "{}").jsonString()) { [weak self] _ in
            // Let it leave before the socket goes.
            (self?.queue ?? DispatchQueue.global()).asyncAfter(deadline: .now() + 0.3) { link.close() }
        }
    }

    public func setNickname(_ name: String, for deviceId: String) {
        queue.async { [self] in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            nicknames[deviceId] = trimmed.isEmpty ? nil : String(trimmed.prefix(40))
            saveSettings()
            schedulePublish()
        }
    }

    /// The user's "Device name" setting: what peers see this device as.
    /// Empty (or blank) goes back to the OS default. Peers pick it up from
    /// the next beacon or handshake.
    public func setDeviceName(_ name: String) {
        queue.async { [self] in
            let cleaned = DeviceName.clean(name) ?? ""
            guard cleaned != deviceNameOverride else { return }
            deviceNameOverride = cleaned
            saveSettings()
            log(cleaned.isEmpty ? "device name reset to default" : "device name set")
            schedulePublish()
        }
    }

    /// The OS default name, from the app (UIKit, on the main actor). Stored
    /// with the other settings so the Share extension and background rounds
    /// use it without touching UIKit.
    public func setSystemDeviceName(_ name: String) {
        queue.async { [self] in
            let cleaned = DeviceName.clean(name) ?? ""
            guard cleaned != systemDeviceName else { return }
            systemDeviceName = cleaned
            saveSettings()
            schedulePublish()
        }
    }

    /// This device's own id, however it is spelt (see
    /// WireSignature.canonicalPublicKey).
    func isOwnIdentity(_ id: String) -> Bool {
        id == ownId || (ownKey != nil && WireSignature.canonicalPublicKey(id) == ownKey)
    }

    /// The name on the wire: the user's setting, else the OS default.
    var ownDeviceName: String? {
        DeviceName.clean(deviceNameOverride) ?? DeviceName.clean(systemDeviceName)
    }

    /// Derives the passcode key (PBKDF2, 210,000 rounds - off the engine queue)
    /// and starts advertising the proof. Completion on the main queue.
    public func setPassphrase(_ passphrase: String, completion: @escaping (Bool) -> Void) {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let key = PassphraseAuth.deriveKey(passphrase: trimmed)
            queue.async { [self] in
                // A first passcode is set to be used: Auto connect comes on.
                if passphraseKey == nil && !autoConnect {
                    autoConnect = true
                    autoConnectSettled = true
                    saveSettings()
                }
                passphraseKey = key
                secrets.set(key, for: Self.passphraseSecretKey)
                cachedProof = PassphraseAuth.proof(key: key, deviceId: ownId)
                log("passcode set")
                schedulePublish()
                if running {
                    beaconTick()
                    udpSweep(force: true)
                    tcpSweep(force: true, reason: "passcode")
                }
                DispatchQueue.main.async { completion(true) }
            }
        }
    }

    public func clearPassphrase() {
        queue.async { [self] in
            passphraseKey = nil
            cachedProof = nil
            secrets.set(nil, for: Self.passphraseSecretKey)
            // Nothing to connect with: the next passcode turns it on again.
            autoConnectSettled = true
            if autoConnect {
                autoConnect = false
                saveSettings()
            }
            log("passcode cleared")
            schedulePublish()
        }
    }

    /// This device's off-LAN (Tailscale) IPv4, advertised in beacons and the
    /// pairing payload. Only IPv4 is accepted: the beacon is colon-delimited.
    public func setTailscaleIP(_ ip: String) {
        queue.async { [self] in
            let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
            tailscaleIP = trimmed
            saveSettings()
            schedulePublish()
        }
    }

    func saveSettings() {
        var settings: [String: Any] = [
            "tailscale_ip": tailscaleIP,
            "nicknames": nicknames,
            "device_name": deviceNameOverride,
            "system_device_name": systemDeviceName,
        ]
        // Left out until it rests on a definite answer (see settleAutoConnect).
        if autoConnectSettled { settings[Self.autoConnectSetting] = autoConnect }
        settingsFile.write(settings)
    }

    // MARK: - History API

    /// Never touches the clipboard. The item is remembered as deleted (by its
    /// signature) BEFORE it goes, so a peer that still has it can't bring it
    /// back with its next history_batch, and every connected peer that speaks
    /// sync version 2 is told to delete it too (an older one keeps its copy; the
    /// ones offline learn from our next history_head). Its file blob goes too,
    /// unless another remaining item has the same bytes.
    ///
    /// The card is every entry with that content (the list shows one card per
    /// content, see StackPlanner.rows): they all go, or a hidden twin would
    /// show up as the deleted item coming back.
    public func deleteItem(id: String) {
        queue.async { [self] in
            guard let entry = history.entries.first(where: { HistoryStore.identity(of: $0) == id }) else {
                schedulePublish() // already gone: just refresh the list
                return
            }
            let doomed = twins(of: entry)
            deleted.add(doomed)
            removeFromHistory(doomed)
            broadcastDeletion(of: doomed)
            schedulePublish()
        }
    }

    /// `entry` and every other history entry with the same content.
    func twins(of entry: ClipboardEntry) -> [ClipboardEntry] {
        guard let key = contentKey(of: entry) else { return [entry] }
        let id = HistoryStore.identity(of: entry)
        return [entry] + history.entries.filter { HistoryStore.identity(of: $0) != id && contentKey(of: $0) == key }
    }

    /// ContentPrint.key, kept by identity (see `contentKeys`).
    /// `identity` is the entry's HistoryStore.identity when the caller has it.
    func contentKey(of entry: ClipboardEntry, identity: String? = nil) -> String? {
        let id = identity ?? HistoryStore.identity(of: entry)
        if let known = contentKeys[id] { return known }
        // A picture kept out of history.json has its print stored with it.
        let key = history.contentKey(of: entry, identity: id)
        contentKeys[id] = .some(key)
        return key
    }

    /// The prints of what every device already has, for a share or a drop
    /// (sync-dedupe-spec 1.4): newest(`count`) of the history as it is now,
    /// before the share starts. Completion on the main queue.
    public func makeSendFilter(newest count: Int, completion: @escaping (SendFilter) -> Void) {
        queue.async { [self] in
            let newest = ContentPrint.newest(history.entries, count: count, timestamp: { $0.timestamp })
            let filter = SendFilter(prints: Set(newest.compactMap { contentKey(of: $0) }))
            DispatchQueue.main.async { completion(filter) }
        }
    }

    /// The prints of every history entry, and of newest(`count`), for the
    /// app's check of a clipboard capture (sync-dedupe-spec 1.3) - as the
    /// history is once the work already queued is done. The app's snapshot can
    /// be a moment behind: items the Share extension stored come in with the
    /// reload on coming back, and an item just sent is in the history before
    /// the list. Completion on the main queue.
    public func contentPrints(newest count: Int, completion: @escaping (_ all: Set<String>, _ newest: Set<String>) -> Void) {
        queue.async { [self] in
            let all = Set(history.entries.compactMap { contentKey(of: $0) })
            let newest = Set(ContentPrint.newest(history.entries, count: count, timestamp: { $0.timestamp }).compactMap { contentKey(of: $0) })
            DispatchQueue.main.async { completion(all, newest) }
        }
    }

    /// The app's count of the user's own clipboard changes, whenever it moves.
    public func noteClipboardGeneration(_ generation: Int) {
        queue.async { [self] in clipboardGeneration = generation }
    }

    /// The user opened a stack in the Synced list: its items are ordinary cards
    /// from now on, still together right under the front card, and it never
    /// closes again. Memory only.
    public func dissolveGroup(id: String) {
        queue.async { [self] in
            batchGroups.dissolve(id: id)
            schedulePublish()
        }
    }

    /// Like deleteItem for every item: remembered as deleted first, so a peer's
    /// next history_batch doesn't bring them back, and version 2 peers that are
    /// connected delete them too. Also drops waiting and in-flight file
    /// transfers (the HarmonyOS fix), so one finishing later can't apply.
    public func clearHistory() {
        queue.async { [self] in
            // Everything that's about to go, including anything the Share
            // extension added since this process last looked.
            history.reload()
            let everything = history.entries
            deleted.add(everything)
            history.clear()
            broadcastDeletion(of: everything)
            batchGroups.removeAll()
            dropUnreferencedFiles()
            files.clearExports()
            schedulePublish()
        }
    }

    /// The stored bytes for a file entry, copied to a human-readable name for
    /// sharing / Quick Look / saving. Nil while still transferring.
    ///
    /// Deliberately NOT on the engine queue: FileStore's lookups are plain
    /// filesystem calls, and the UI calls this while rendering - it must
    /// never wait behind a large history batch being built.
    public func exportURL(for payload: FilePayload) -> URL? {
        guard files.exists(payload.fileHash) else { return nil }
        return try? files.exportCopy(hash: payload.fileHash, fileName: payload.fileName)
    }

    public func blobURL(forHash hash: String) -> URL? {
        files.exists(hash) ? files.url(for: hash) : nil
    }

    // MARK: - Publishing

    func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        queue.asyncAfter(deadline: .now() + 0.05) { [self] in
            publishScheduled = false
            let snapshot = buildSnapshot()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.syncEngine(self, didUpdate: snapshot)
            }
        }
    }

    func notice(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.syncEngine(self, notice: message)
        }
    }

    func log(_ message: String) {
        config.logSink?(message)
        logLines.insert(LogLine(message: message), at: 0)
        if logLines.count > 100 { logLines.removeLast(logLines.count - 100) }
        schedulePublish()
    }

    func displayName(for deviceId: String) -> String {
        nicknames[deviceId] ?? peerName(for: deviceId) ?? DeviceLabel.short(deviceId)
    }

    /// The name a peer gave itself: the one stored from the handshake of a
    /// connection that decrypted a line, else - for a stranger, or a paired
    /// device with none stored yet - the latest heard this session (beacon or
    /// handshake line), which a beacon can change but never overrides a
    /// stored one.
    /// Every address we know for a device and why, the connection's first.
    private func addressDetails(for id: String, connectionAddress: String?) -> [DeviceAddress] {
        var sources: [String: [DeviceAddress.Source]] = [:]
        var seenAt: [String: Date] = [:]
        func note(_ ip: String?, _ source: DeviceAddress.Source, at date: Date? = nil) {
            guard let ip, !ip.isEmpty else { return }
            if sources[ip]?.contains(source) != true { sources[ip, default: []].append(source) }
            if let date, date > (seenAt[ip] ?? .distantPast) { seenAt[ip] = date }
        }
        if let sighting = sightings[id] {
            for (ip, date) in sighting.addresses { note(ip, .heard, at: date) }
            note(sighting.advertisedAddress, .advertised)
        }
        note(trust.device(id)?.address, .stored)
        note(connectionAddress, .reached, at: links[id]?.connectedAt)
        func rank(_ a: DeviceAddress) -> Int {
            if a.inUse { return 0 }
            switch a.kind {
            case .lan: return 1
            case .tailscale: return 2
            case .other: return 3
            }
        }
        return sources.map { DeviceAddress(ip: $0.key, inUse: $0.key == connectionAddress, sources: $0.value, lastSeen: seenAt[$0.key]) }
            .sorted {
                let (x, y) = (rank($0), rank($1))
                if x != y { return x < y }
                if $0.lastSeen != $1.lastSeen { return ($0.lastSeen ?? .distantPast) > ($1.lastSeen ?? .distantPast) }
                return $0.ip < $1.ip
            }
    }

    func peerName(for deviceId: String) -> String? {
        trust.device(deviceId)?.name ?? sightings[deviceId]?.name ?? blocks.device(deviceId)?.name
    }

    public var pairingPayloadAddress: String? {
        let ts = tailscaleIP
        if !ts.isEmpty { return ts }
        return status.lanAddress
    }

    func buildSnapshot() -> EngineSnapshot {
        var s = EngineSnapshot()
        s.ownDeviceId = ownId
        let ordered = history.newestFirst
        // Each entry's identity, worked out once per change of the history.
        let identities = history.newestFirstIdentities
        let alive = Set(identities)
        // Deleted, cleared or cut by the 100-item cap: a block shrinks with its members.
        if !batchGroups.blocks.isEmpty { batchGroups.prune(keeping: alive) }
        if contentKeys.count > alive.count { contentKeys = contentKeys.filter { alive.contains($0.key) } }
        if entryFacts.count > alive.count { entryFacts = entryFacts.filter { alive.contains($0.key) } }
        s.items = zip(ordered, identities).map { makeItem($0, id: $1) }
        s.blocks = batchGroups.blocks
        s.devices = buildDeviceRows()
        // Only links whose peer has answered count.
        s.connectedCount = links.values.filter(\.hasReceivedSessionLine).count
        s.network = status
        s.log = logLines
        s.pairingRequests = pendingRequests.map {
            PairingRequest(deviceId: $0.link.peerDeviceId, address: $0.address, name: $0.link.peerName, date: $0.date, initiatedByUs: $0.link.direction == .outbound)
        }
        s.hasPassphrase = passphraseKey != nil
        s.autoConnect = activePassphraseKey != nil
        s.tailscaleIP = tailscaleIP
        s.localAddresses = NetworkInterfaces.displayAddresses()
        // Includes our LAN address when there is no Tailscale IP: without an
        // Address, HarmonyOS refuses to dial a scanned code and Android has
        // nothing to dial either, since neither can hear our beacons.
        // Serialised again only when the key, address or name changed.
        let pairing = PairingInfo(publicKey: ownId, address: pairingPayloadAddress, name: ownDeviceName)
        if pairingPayloadCache?.info != pairing { pairingPayloadCache = (pairing, pairing.jsonString()) }
        s.pairingPayload = pairingPayloadCache?.json ?? ""
        s.transfers = incoming.mapValues { TransferProgress(fileName: $0.fileName, received: $0.received, total: $0.total) }
        s.sweeping = sweeping
        s.nicknames = nicknames
        var names: [String: String] = [:]
        // The same rule as the Devices rows: a stored name beats a beacon's.
        for id in trust.all.map(\.publicKey) + Array(sightings.keys) { names[id] = peerName(for: id) }
        // A pairing prompt names its peer even after the sighting ages out.
        for request in pendingRequests where names[request.link.peerDeviceId] == nil { names[request.link.peerDeviceId] = request.link.peerName }
        for device in blocks.all where names[device.publicKey] == nil { names[device.publicKey] = device.name }
        s.deviceNames = names
        s.deviceName = ownDeviceName ?? ""
        s.deviceNameOverride = deviceNameOverride
        s.systemDeviceName = systemDeviceName
        return s
    }

    /// `id` is the entry's HistoryStore.identity.
    private func makeItem(_ entry: ClipboardEntry, id: String) -> SyncedItem {
        let facts: EntryFacts
        if let known = entryFacts[id] {
            facts = known
        } else {
            facts = EntryFacts(
                kind: SyncedItem.kind(for: entry),
                filePayload: entry.type == Wire.EntryType.file ? FilePayload.parse(entry.content) : nil,
                date: DotNetTimestamp.date(entry.timestamp)
            )
            entryFacts[id] = facts
        }
        let payload = facts.filePayload
        let isOwn = entry.deviceId == ownId
        var item = SyncedItem(
            id: id,
            entry: entry,
            isOwn: isOwn,
            kind: facts.kind,
            filePayload: payload,
            fileAvailable: payload.map { files.exists($0.fileHash) } ?? (entry.type != Wire.EntryType.file),
            date: facts.date,
            sourceLabel: isOwn ? String(localized: "This device") : displayName(for: entry.deviceId),
            contentKey: contentKey(of: entry, identity: id)
        )
        item.inlineURL = history.inlineURL(for: entry, identity: id)
        item.needsSpace = payload.map { needsSpace.contains(FileStore.key($0.fileHash)) } ?? false
        return item
    }

    private func buildDeviceRows() -> [DeviceRow] {
        // Paired devices and blocked ones always have a row; strangers only
        // while they've been heard from recently.
        var ids: [String] = trust.all.map(\.publicKey) + blocks.all.map(\.publicKey)
        var seen = Set(ids)
        let now = Date()
        for (id, sighting) in sightings where id != ownId && !seen.contains(id) && now.timeIntervalSince(sighting.lastSeen) < 300 {
            ids.append(id)
            seen.insert(id)
        }
        let rows = ids.map { id -> DeviceRow in
            let sighting = sightings[id]
            let trusted = trust.device(id)
            // The LAN address it was last heard from (beacon sender) or
            // reached at (a link's remote end), then where we last reached it
            // and its own off-LAN (Tailscale) address. Older addresses from
            // the sighting stay dial candidates but aren't shown.
            let lastHeard = sighting?.addresses.max { $0.value < $1.value }?.key
            var addresses: [String] = []
            for a in [lastHeard, trusted?.address, sighting?.advertisedAddress].compactMap({ $0 }) where !a.isEmpty && !addresses.contains(a) {
                addresses.append(a)
            }
            let lastSeen = [sighting?.lastSeen, links[id]?.connectedAt].compactMap { $0 }.max()
            let connectionAddress = links[id]?.remoteAddress.flatMap { $0.isEmpty ? nil : $0 }
            // Linked is not connected: a device that is trusted here and was dialled may
            // not have accepted yet (`waiting`) - nothing is exchanged until it has.
            let proven = links[id]?.hasReceivedSessionLine == true
            var row = DeviceRow(
                deviceId: id,
                name: nicknames[id] ?? peerName(for: id),
                trusted: trusted != nil,
                connected: proven,
                addresses: addresses,
                lastSeen: lastSeen,
                nearby: links[id] != nil || (sighting.map { now.timeIntervalSince($0.lastSeen) < 30 } ?? false),
                blocked: blocks.isBlocked(id),
                connectionAddress: connectionAddress,
                addressDetails: addressDetails(for: id, connectionAddress: connectionAddress)
            )
            row.waiting = trusted != nil && links[id] != nil && !proven
            return row
        }
        // Stable: sorting by connection state and last-seen time made a row
        // jump to the top on every beacon or new connection.
        return rows.sorted(by: DeviceRow.displayOrder)
    }
}

// MARK: - Supporting types

struct Sighting {
    var lastSeen: Date
    /// Addresses this device was actually reached at or heard from, with when.
    var addresses: [String: Date] = [:]
    var beaconPort: Int?
    var advertisedAddress: String?
    /// The latest name it gave itself (beacon or handshake); a message
    /// without one never clears it, but a connection that closes without
    /// decrypting a line takes its handshake's name with it (linkClosed).
    /// Memory only, for display.
    var name: String?
}

struct Backoff {
    var strikes: Int
    var until: Date
}

/// What the list shows of a history entry that only depends on the entry
/// itself (see SyncEngine.entryFacts).
struct EntryFacts {
    let kind: SyncedItem.Kind
    let filePayload: FilePayload?
    let date: Date?
}

struct PendingPairing {
    let link: PeerLink
    let address: String?
    let date = Date()
}

struct PendingFile {
    var entry: ClipboardEntry
    var apply: Bool
    /// When it was set to go on the clipboard, the user's clipboard generation
    /// then, and its place among the entries meant for the clipboard (see
    /// SyncEngine.clipboardGeneration): bytes that land more than `applyLimit`
    /// later, after the user changed the clipboard, or after a newer entry was
    /// meant for it, only finish its card - they must not replace something
    /// newer there.
    var armedAt: Date? = nil
    var armedGeneration = 0
    var armedSerial = 0

    static let applyLimit: TimeInterval = 10 * 60

    func mayApply(now: Date, generation: Int, serial: Int) -> Bool {
        guard apply, let armedAt else { return false }
        return armedGeneration == generation && armedSerial == serial && now.timeIntervalSince(armedAt) <= Self.applyLimit
    }
}

/// What a share or drop must not sign again, because every device already has
/// it (see SyncEngine.makeSendFilter). Each item sent joins it, so two items
/// of one share with the same content go out once. Touched on the engine
/// queue only, one send at a time.
public final class SendFilter {
    var prints: Set<String>

    init(prints: Set<String>) {
        self.prints = prints
    }
}

/// One file streaming, or waiting its turn to stream, to one peer (see
/// streamFile).
struct OutgoingStream {
    let wireHash: String
    let link: PeerLink
    let inFlightKey: String
}

final class IncomingTransfer {
    let wireHash: String
    let fileName: String
    let total: Int64
    let owner: ObjectIdentifier
    /// The sending peer, for counting bad copies (see SyncEngine.badCopies).
    let peerId: String
    let url: URL
    let handle: FileHandle
    var nextIndex = 0
    var received: Int64 = 0
    var lastProgressPublish = Date.distantPast
    /// SHA-256 of every byte written so far, in order. A transfer always
    /// starts at chunk 0 in a fresh object over a fresh, empty file (a
    /// restarted stream is a new IncomingTransfer, see handleFileChunk), so
    /// this is the hash of the file's whole content.
    private var hasher = SHA256()

    init?(wireHash: String, fileName: String, total: Int64, owner: ObjectIdentifier, peerId: String, url: URL) {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url)
        else { return nil }
        self.wireHash = wireHash
        self.fileName = fileName
        self.total = total
        self.owner = owner
        self.peerId = peerId
        self.url = url
        self.handle = handle
    }

    /// Appends `bytes` to the file, and to the hash once they are written.
    func write(_ bytes: Data) throws {
        try handle.write(contentsOf: bytes)
        hasher.update(data: bytes)
    }

    /// Lowercase hex, as ContentHash.sha256Hex(fileAt:) gives for the file.
    func writtenHash() -> String {
        hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func abort() {
        try? handle.close()
        try? FileManager.default.removeItem(at: url)
    }
}

/// Human labels for device IDs. Every P-256 SPKI starts with the same 36
/// base64 characters, so a prefix can't tell devices apart; every platform
/// shows this hash fingerprint instead (docs/protocol.md, Fingerprint).
public enum DeviceLabel {
    /// Fingerprints already worked out: card bodies, unnamed peers' labels and
    /// log lines ask for the same few again and again, from the main thread and
    /// the engine queue alike (hence the lock). Ids come off the network, so
    /// the cache is emptied once it holds `maxCached`, never grown without end.
    private static var cache: [String: String] = [:]
    private static let cacheLock = NSLock()
    private static let maxCached = 256

    public static func fingerprint(_ deviceId: String) -> String {
        cacheLock.lock()
        let cached = cache[deviceId]
        cacheLock.unlock()
        if let cached { return cached }
        let digest = SHA256.hash(data: Data(deviceId.utf8))
        let hex = digest.prefix(4).map { String(format: "%02X", $0) }.joined()
        let label = "\(hex.prefix(4))·\(hex.suffix(4))"
        cacheLock.lock()
        if cache.count >= maxCached { cache.removeAll(keepingCapacity: true) }
        cache[deviceId] = label
        cacheLock.unlock()
        return label
    }

    public static func short(_ deviceId: String) -> String {
        String(localized: "Device \(fingerprint(deviceId))")
    }
}
