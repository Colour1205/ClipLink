package io.uaena.cliplink.engine

import android.content.Context
import android.net.Uri
import android.net.wifi.WifiManager
import android.util.Log
import io.uaena.cliplink.clipboard.Capture
import io.uaena.cliplink.clipboard.ClipboardBridge
import io.uaena.cliplink.core.B64
import io.uaena.cliplink.core.CaptureVerdict
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.core.ContentKeys
import io.uaena.cliplink.core.ContentPrint
import io.uaena.cliplink.core.DeviceIdentity
import io.uaena.cliplink.core.DotNetTimestamp
import io.uaena.cliplink.core.Ipv4
import io.uaena.cliplink.core.Signing
import io.uaena.cliplink.core.classifyCapture
import io.uaena.cliplink.core.describeError
import io.uaena.cliplink.core.newestEntries
import io.uaena.cliplink.core.ownWriteVerdict
import io.uaena.cliplink.core.tagAsBatch
import io.uaena.cliplink.net.ConnectionGate
import io.uaena.cliplink.net.Discovery
import io.uaena.cliplink.net.FilePayload
import io.uaena.cliplink.net.PairingInfo
import io.uaena.cliplink.net.PeerConnection
import io.uaena.cliplink.net.PeerLink
import io.uaena.cliplink.net.Protocol
import io.uaena.cliplink.net.SyncManager
import io.uaena.cliplink.share.ShareIntake
import io.uaena.cliplink.share.ShareOutcome
import io.uaena.cliplink.store.BlockStore
import io.uaena.cliplink.store.DeletedStore
import io.uaena.cliplink.store.DeviceSettings
import io.uaena.cliplink.store.FileStore
import io.uaena.cliplink.store.HistoryStore
import io.uaena.cliplink.store.PassphraseKeyStore
import io.uaena.cliplink.store.PrefsHistoryFloors
import io.uaena.cliplink.store.TrustStore
import io.uaena.cliplink.store.sameDeviceId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap

/**
 * Everything that isn't UI. Owns identity, discovery, the TCP listener, the
 * peer connections and the local stores, and exposes the whole thing to
 * Compose as StateFlows.
 *
 * A process-wide singleton (see ClipLinkApplication) rather than a ViewModel:
 * sync has to survive the Activity being destroyed and recreated, and the
 * foreground service needs the exact same instance the UI is looking at.
 *
 * Nothing in here is allowed to take the process down. Every coroutine runs
 * under [crashGuard], which logs what escaped and carries on, the loops that
 * must keep going (reconnecting, accepting, housekeeping) catch their own
 * failures per pass, and a failure that matters to the user - the listener
 * down, the identity key unavailable - is shown through [serverFault].
 */
class ClipLinkEngine(context: Context) {

    private val appContext = context.applicationContext

    /**
     * What an exception nobody caught - an Error included: a StackOverflowError
     * from a hostile document, an OutOfMemoryError from a huge one, a Keystore
     * ProviderException - comes to. On a plain scope it would reach the
     * thread's uncaught-exception handler and kill the app.
     */
    private val crashGuard = CoroutineExceptionHandler { _, error ->
        Log.e(TAG, "uncaught in a coroutine", error)
        log("internal error: ${describeError(error)}")
    }

    /**
     * Dispatchers.IO, not Default: most of what runs here blocks - Keystore
     * signing (binder IPC), the history's write and fsync, each connection's
     * handler (shared with SyncManager) storing big entries. Default has only
     * as many threads as cores, so a copy, a sync burst and a stack opening
     * together could block all of them and stall everything else queued
     * there. IO shares Default's threads, so CPU work is no slower; ordering
     * comes from the channels and locks, never from the dispatcher. The one
     * CPU-heavy job, the passcode derivation, asks for Default itself.
     */
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO + crashGuard)

    val trustStore = TrustStore(appContext)
    val blockStore = BlockStore(appContext)

    /** Devices whose pairing requests are held back for a while - see [RequestQuiet]. */
    private val requestQuiet = RequestQuiet()

    /** Trusted devices that should have dialled this one and have not - see [DialFallback]. */
    private val dialFallback = DialFallback()
    val passphraseKeyStore = PassphraseKeyStore(appContext)
    val deviceSettings = DeviceSettings(appContext)
    val fileStore = FileStore(appContext)
    private val historyStore = HistoryStore(appContext, fileStore, DeletedStore(appContext))
    val clipboard = ClipboardBridge(appContext, fileStore)
    val shareIntake = ShareIntake(appContext, fileStore)

    private val identity = DeviceIdentity()
    private val discovery = Discovery()
    private val historyFloors = PrefsHistoryFloors(appContext)
    private val syncManager = SyncManager(
        scope,
        historyStore,
        trustStore,
        fileStore,
        clipboardGeneration = { clipboard.generation },
        floors = historyFloors,
    )

    /** Each history entry's content print, worked out once - see [ContentKeys]. */
    private val contentKeys = ContentKeys()

    /**
     * Received entries to put on the clipboard, in the order they arrived:
     * one coroutine takes them, so a file copy (any size, see
     * ClipboardBridge.contentUriFor) no longer runs on - and stalls - the
     * peer's message handler, and an older item can still never land after a
     * newer one. Each element is one clipboard write: one entry, or a group
     * copied together (see [batchCollector]). See [applyReceived].
     */
    private val applyQueue = Channel<List<ClipboardEntry>>(Channel.UNLIMITED)

    /** Live entries copied together on another device, gathered to go on the clipboard in one write. */
    private val batchCollector = BatchCollector(
        scope,
        generation = { clipboard.generation },
        isKept = { entry -> !historyStore.isDeleted(entry) && historyStore.all().any { it.deletionKey == entry.deletionKey } },
        hasBytes = { entry ->
            entry.type != ClipboardEntry.TYPE_FILE ||
                FilePayload.parse(entry.content)?.let { fileStore.exists(it.fileHash) } ?: true
        },
        onApply = { group -> applyReceived(group) },
    )

    /** Which items arrived together, and in what order - memory only, see [BatchGroups]. */
    private val batchGroups = BatchGroups()

    /** Caps the sockets that have connected and not yet proved anything - see [admit]. */
    private val handshakeGate = ConnectionGate()

    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private var reconnectJob: Job? = null
    private var housekeepingJob: Job? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    /** Guards [multicastLock]: connections, beacons and the lifecycle all decide on it - see [updateMulticastLock]. */
    private val multicastGuard = Any()

    /** Whether discovery is (meant to be) running - the multicast lock is only ever held while it is. */
    @Volatile
    private var discoveryActive = false

    /**
     * Whether any of the app's screens is showing (ProcessLifecycleOwner's
     * start and stop, see ClipLinkApplication). False until one is: an engine
     * the service started on its own is in the background.
     */
    @Volatile
    private var appVisible = false

    /** Peers a dial is already in flight for - stops a beacon every 2s piling up attempts. */
    private val connectingTo: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())

    /** Latest beacon per device id, for addresses and live "seen recently" state - aged out, and bounded. */
    private val beaconBook = BeaconBook()

    /** Names heard this session, by beacon or handshake - memory only, see [rememberProvenName]. */
    private val peerNames = PeerNames()

    /** The remote address of each peer's most recent connection, for the Devices tab. */
    private val connectionAddresses = ConcurrentHashMap<String, String>()

    /** The connection a pairing prompt is about, and the prompt - always changed together, under [pairingLock]. */
    private var pendingPairingConnection: PeerConnection? = null
    private var pendingPairingSince = 0L
    private val pairingLock = Any()

    /** Whether strangers can find this device and ask to pair - see [Discoverability]. */
    private val visibility = StrangerVisibility(Discoverability.fromStored(deviceSettings.discoverability))

    /** Told when a pairing request arrives and when it is settled - set by the Application. See [PairingAlerts]. */
    @Volatile
    var pairingAlerts: PairingAlerts? = null

    // ---- observable state -------------------------------------------------

    private val _ownDeviceId = MutableStateFlow("")
    val ownDeviceId: StateFlow<String> = _ownDeviceId.asStateFlow()

    private val _items = MutableStateFlow<List<SyncedItem>>(emptyList())
    val items: StateFlow<List<SyncedItem>> = _items.asStateFlow()

    private val _devices = MutableStateFlow<List<DeviceRow>>(emptyList())
    val devices: StateFlow<List<DeviceRow>> = _devices.asStateFlow()

    private val _connectedCount = MutableStateFlow(0)
    val connectedCount: StateFlow<Int> = _connectedCount.asStateFlow()

    private val _log = MutableStateFlow<List<LogLine>>(emptyList())
    val log: StateFlow<List<LogLine>> = _log.asStateFlow()

    /** Numbers the log lines (declared up here so it exists before anything can log); log() runs on network threads too. */
    private val logSequence = java.util.concurrent.atomic.AtomicLong()

    private val _pairingRequest = MutableStateFlow<PairingRequest?>(null)
    val pairingRequest: StateFlow<PairingRequest?> = _pairingRequest.asStateFlow()

    private val _hasPassphrase = MutableStateFlow(false)
    val hasPassphrase: StateFlow<Boolean> = _hasPassphrase.asStateFlow()

    /** True while a Set or Change is still deriving its key - Change and Clear wait for it. */
    private val _passphraseBusy = MutableStateFlow(false)
    val passphraseBusy: StateFlow<Boolean> = _passphraseBusy.asStateFlow()

    /** The Auto connect switch (see [AutoConnect]): off, a stored passcode is kept but not used. */
    private val _autoConnect = MutableStateFlow(false)
    val autoConnect: StateFlow<Boolean> = _autoConnect.asStateFlow()

    /** The Discoverability setting, loaded before discovery first starts. */
    val discoverability: StateFlow<Discoverability> = visibility.mode

    private val _tailscaleIp = MutableStateFlow("")
    val tailscaleIp: StateFlow<String> = _tailscaleIp.asStateFlow()

    /** The name typed on the Me screen; empty means [defaultDeviceName] is used. */
    private val _deviceNameOverride = MutableStateFlow("")
    val deviceNameOverride: StateFlow<String> = _deviceNameOverride.asStateFlow()

    /** What the phone itself is called - the fallback when there is no override. */
    private val _defaultDeviceName = MutableStateFlow("")
    val defaultDeviceName: StateFlow<String> = _defaultDeviceName.asStateFlow()

    private val _discoveryRunning = MutableStateFlow(false)
    val discoveryRunning: StateFlow<Boolean> = _discoveryRunning.asStateFlow()

    private val _toast = MutableStateFlow<String?>(null)
    val toast: StateFlow<String?> = _toast.asStateFlow()

    private val _serverFault = MutableStateFlow<String?>(null)

    /**
     * Why this device can't take connections - or can't start at all: the TCP
     * port is held by something else, the listener keeps failing, the
     * identity key can't be opened. A sentence for the user, or null while
     * all is well. Set while the problem lasts, and cleared when the engine has
     * recovered (it keeps retrying in the background), like the Windows
     * engine's `Faulted`. Nothing shows it yet.
     */
    val serverFault: StateFlow<String?> = _serverFault.asStateFlow()

    private val faultLock = Any()
    private val faults = LinkedHashMap<String, String>()

    /**
     * Written on an IO thread whenever the passcode is set, changed or
     * cleared, and read by the beacon loop on another - volatile so the very
     * next beacon carries the new proof (or none) instead of a stale one.
     */
    @Volatile
    private var cachedProof: String? = null
    private val passphraseStateLock = Any()

    /**
     * Bumped by every Set, Change and Clear, under [passphraseStateLock]. A
     * Set stores its key only if nothing bumped it while the key was being
     * derived - otherwise a Clear tapped mid-derivation would be silently
     * undone the moment the older Set finished.
     */
    private var passphraseGeneration = 0L
    private var derivationsInFlight = 0
    private var started = false

    /**
     * Serialises discovery restarts. Cold start and onResume both trigger one,
     * and on a normal launch they fire within milliseconds of each other on
     * different coroutines - two concurrent start() calls race the socket and
     * scope fields, and the loser leaks a bound socket that then makes the
     * next bind fail with EADDRINUSE. After that nothing is ever discovered
     * again for the life of the process.
     */
    private val discoveryLock = Mutex()

    /**
     * The clipboard, one reader or writer at a time: a capture (from the read
     * until what it read is recorded) and a received item being applied (from
     * the write until it is recorded) never overlap. Otherwise an apply
     * landing between a capture's read and its check takes the record over,
     * and a clip that was already synced goes out again. Also one capture at
     * a time: the on-open one and a tap on the paste button can overlap, and
     * would both import a copied file.
     */
    private val clipboardLock = Mutex()

    /** Discovery was stopped because the app went to the background with keep-alive off - see [onBackground]. */
    @Volatile
    private var discoveryPaused = false

    private val itemsLock = Any()
    private val devicesLock = Any()

    // ---- lifecycle --------------------------------------------------------

    @Synchronized
    fun start() {
        if (started) return
        started = true

        syncManager.onConnectionsChanged = { _ ->
            // Only links whose peer has answered count (see SyncManager.provenCount).
            _connectedCount.value = syncManager.provenCount
            // refreshDevices also decides the multicast lock: a trusted link
            // that dropped wants beacons heard again.
            refreshDevices()
        }
        syncManager.onLog = { message -> log(message) }
        syncManager.onUnpaired = { id ->
            // The peer removed this device (or ignored its request): drop it here too.
            forgetTrust(id)
            connectionAddresses.remove(id)
            refreshDevices()
            log("${shortIdOf(id)} removed this device - it is no longer trusted here either")
        }
        syncManager.onEntryApplied = { entry -> onEntryReceived(entry) }
        syncManager.onHistoryChanged = { refreshItems() }
        syncManager.onBatchStored = ::noteBatchGroup
        syncManager.onHeadStored = ::noteHeadGroup
        syncManager.onSyncStored = ::noteSyncGroup
        syncManager.onLiveStored = ::noteLive
        syncManager.onHeadSettled = { groupId -> if (batchGroups.complete(groupId, emptyList())) refreshItems() }
        syncManager.onBatchApplied = { batch -> onBatchReceived(batch) }
        syncManager.onFileStored = {
            refreshItems()
            // A group copied together may have been waiting for these bytes.
            batchCollector.check()
        }
        syncManager.onBatchMember = { entry -> onBatchMemberReceived(entry) }
        syncManager.onSessionProven = { conn ->
            rememberProvenName(conn)
            // The peer accepted: waiting becomes connected.
            _connectedCount.value = syncManager.provenCount
            refreshDevices()
        }
        syncManager.onConnectionClosed = { conn -> forgetUnprovenName(conn) }
        historyStore.onProblem = { message -> log(message) }
        passphraseKeyStore.onLog = { message -> log(message) }

        scope.launch { applyInOrder() }
        scope.launch { boot() }
    }

    /**
     * The start-up sequence. Each step stands alone: one that fails is logged
     * and the rest still run, so a Keystore hiccup in one place doesn't leave
     * the app listening for nobody, or never listening at all.
     */
    private suspend fun boot() {
        // Its own step, first: another setting failing to read can't skip it.
        step("storing discoverability") { storeDiscoverability() }
        if (!openIdentity()) return
        // After the id - a capture waits for that (see readyOwnId), so
        // this mustn't hold it up - but before the TCP server starts and
        // before the first refreshItems, so a 0-byte file's blob is there
        // for it. A dial onForeground makes meanwhile is safe: the sweep
        // spares every file this process has touched.
        step("tidying stored files") { tidyFileStore() }
        step("reading settings") {
            loadTailscaleIp()
            _deviceNameOverride.value = deviceSettings.deviceNameOverride
            _defaultDeviceName.value = deviceSettings.systemDeviceName()
        }
        step("reading the passcode") { refreshPassphraseState() }
        step("loading the history") {
            refreshItems()
            refreshDevices()
        }

        startTcpServer()
        step("starting discovery") { restartDiscovery() }

        // The interval timer doesn't fire immediately, and this call has to
        // run AFTER ownDeviceId is set: every tie-breaker below compares
        // against it, and running with it still empty makes every peer's
        // key read as ">= ours" and get skipped - a false "let them dial
        // us" decision, not a real one.
        step("reconnecting") { reconnectOffLanPeers() }
        reconnectJob = scope.launch {
            while (isActive) {
                delay(RECONNECT_INTERVAL_MS)
                // Per pass: one throw must not end reconnecting for the session.
                step("reconnecting") { reconnectOffLanPeers() }
            }
        }
        housekeepingJob = scope.launch {
            while (isActive) {
                delay(HOUSEKEEPING_INTERVAL_MS)
                step("housekeeping") {
                    pruneBeacons()
                    // Always: a trusted device that went quiet stops being "here"
                    // without any event to say so. The state flow drops a list
                    // that came out equal, so this costs nothing when nothing changed.
                    refreshDevices()
                    syncManager.tidyTransfers()
                    expireStalePairingRequest()
                    dropHungUpPairingRequest()
                }
            }
        }
    }

    /**
     * Opens this device's identity key - and keeps trying, with growing
     * pauses, if the Keystore won't (it can fail transiently, e.g. while the
     * device is still unlocking). Nothing works without an id, so the
     * failure is shown as [serverFault] meanwhile. False only if cancelled.
     */
    private suspend fun openIdentity(): Boolean {
        var pause = IDENTITY_RETRY_MIN_MS
        while (currentCoroutineContext().isActive) {
            try {
                val id = withContext(Dispatchers.IO) {
                    identity.ensureKey()
                    identity.publicKeyBase64()
                }
                _ownDeviceId.value = id
                setFault(FAULT_IDENTITY, null)
                return true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log("couldn't open this device's key: ${describeError(e)} - retrying")
                setFault(FAULT_IDENTITY, "This device's security key can't be opened (${describeError(e)}). Retrying.")
                delay(pause)
                pause = (pause * 2).coerceAtMost(IDENTITY_RETRY_MAX_MS)
            }
        }
        return false
    }

    /** [block], with whatever it throws logged instead of thrown - see [boot]. */
    private suspend fun step(what: String, block: suspend () -> Unit) {
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            log("$what failed: ${describeError(e)}")
        }
    }

    private fun setFault(source: String, message: String?) {
        synchronized(faultLock) {
            if (message == null) faults.remove(source) else faults[source] = message
            _serverFault.value = faults.values.firstOrNull()
        }
    }

    /**
     * Called when the app comes back to the foreground. A backgrounded app's
     * UDP socket can be quietly torn down by the OS, and a same-LAN reconnect
     * is entirely beacon-driven - so without restarting discovery here, a peer
     * that was fine before the app was backgrounded can take seemingly forever
     * to come back.
     */
    fun onForeground(capture: Boolean = true) {
        appVisible = true
        if (!started) return
        // The on-open capture, unless the caller runs it itself once the
        // window has focus (see [captureOnOpen]). First, and on its own: it
        // used to wait behind the reconnects below, each stored peer that was
        // away costing a 3 s connect timeout, so with a few of them the
        // capture ran seconds after the app came up - when the user may
        // already have left it, and the clipboard is unreadable.
        if (capture) captureOnOpen()
        discoveryPaused = false
        scope.launch {
            // The phone may have been renamed in system settings while away.
            // With no override set, that new name is ours from the next beacon.
            step("reading the device name") { _defaultDeviceName.value = deviceSettings.systemDeviceName() }
            step("restarting discovery") { restartDiscovery() }
            step("reconnecting") { reconnectOffLanPeers() }
        }
    }

    /**
     * The only automatic capture Android permits: the clipboard is readable
     * exactly while this app has input focus. The Activity calls this once
     * its window has focus - which comes after onResume, and a read made
     * before it is refused without a word, so a copy was sometimes simply
     * not synced. Silent when there is nothing new: the capture rules (see
     * [captureAndBroadcast]) leave whatever ClipLink put there, or already
     * sent, where it is.
     */
    fun captureOnOpen() {
        if (!started) return
        if (deviceSettings.autoCapture) captureAndBroadcast(quiet = true)
    }

    /**
     * The app went to the background. With keep-alive on, the service keeps
     * everything going, as it should. With it off, discovery stops and the
     * multicast lock goes: nothing else stopped them, and a cached process
     * went on beaconing every 2 s with the radio's multicast filter held
     * open - the battery the setting is there to save. Connections are left
     * alone; [onForeground] starts discovery again.
     */
    fun onBackground() {
        appVisible = false
        if (!started) return
        if (deviceSettings.keepAlive) {
            // Discovery goes on; the multicast lock only while it can help.
            updateMulticastLock()
            return
        }
        discoveryPaused = true
        scope.launch {
            step("pausing discovery") {
                discoveryLock.withLock {
                    // The app came back meanwhile: onForeground restarts it, or has.
                    if (!discoveryPaused) return@withLock
                    discovery.stop()
                    _discoveryRunning.value = false
                    discoveryActive = false
                    updateMulticastLock()
                }
            }
        }
    }

    /**
     * Keep-alive was just turned off from outside the app's screens - the
     * notification's Stop. With no screen showing, the app went to the
     * background earlier, with keep-alive still on, and no later stop of a
     * screen would come to pause discovery: the cached process beaconed on.
     * With a screen showing, its stop does it (see [onBackground]).
     */
    fun onKeepAliveStopped() {
        if (!appVisible) onBackground()
    }

    /** One of the app's screens came up (ProcessLifecycleOwner's start): beacons are worth hearing again. */
    fun onAppShown() {
        appVisible = true
        if (started) updateMulticastLock()
    }

    /** Discovery again after [onBackground] paused it, for work that starts without the app coming forward - a share. */
    private fun resumeDiscoveryIfPaused() {
        if (!discoveryPaused) return
        discoveryPaused = false
        scope.launch { step("restarting discovery") { restartDiscovery() } }
    }

    /**
     * Deletes the stored files no item refers to any more - see
     * [HistoryStore.tidyBlobs]. Never stops the start: at worst they wait for
     * the next one.
     */
    private suspend fun tidyFileStore() = withContext(Dispatchers.IO) {
        try {
            val swept = historyStore.tidyBlobs()
            if (swept > 0) log("deleted $swept file(s) no item refers to")
        } catch (e: Exception) {
            log("couldn't tidy stored files: ${e.message}")
        }
    }

    // ---- discovery --------------------------------------------------------

    private suspend fun restartDiscovery() = discoveryLock.withLock {
        val id = _ownDeviceId.value
        if (id.isEmpty()) return@withLock

        discovery.onPeer = { beacon -> onBeacon(beacon) }
        discovery.onError = { where, error ->
            // An EPERM on send at targetSdk 37 means ACCESS_LOCAL_NETWORK was
            // denied, and the symptom (nothing is ever discovered) looks
            // identical to "no peers are running". Say which it is.
            val hint = if (error.message?.contains("EPERM", ignoreCase = true) == true) {
                " - local network permission looks denied"
            } else {
                ""
            }
            log("discovery $where failed: ${error.message}$hint")
            _discoveryRunning.value = discovery.isRunning
        }

        // Held while discovery runs, and not a moment longer than it can:
        // without it the radio drops multicast packets to save power. See
        // updateMulticastLock for when it can't help and goes meanwhile.
        discoveryActive = true
        updateMulticastLock()
        if (startDiscovery(id)) return@withLock
        // A failed bind is the one error that must never be swallowed: it
        // means no peer is ever discovered for the rest of the session,
        // which presents as "sync just doesn't work" with nothing in the
        // log to explain it. Retry once, then report.
        log("discovery failed to start - retrying")
        delay(1000)
        if (!startDiscovery(id)) {
            _discoveryRunning.value = false
            discoveryActive = false
            updateMulticastLock()
        }
    }

    private suspend fun startDiscovery(id: String): Boolean = try {
        discovery.start(
            deviceId = id,
            tcpPort = Protocol.TCP_PORT,
            proof = { cachedProof },
            ownAddress = { _tailscaleIp.value.takeIf { it.isNotEmpty() } },
            ownName = ::ownName,
            broadcasting = visibility::visibleToStrangers,
            // Hidden, a beacon is answered only for a paired device: that is
            // how it still finds this one. Its id is unauthenticated, so a
            // forged one gets our beacon back, which is all - no pairing.
            answers = { beacon ->
                visibility.visibleToStrangers() ||
                    (trustStore.isTrusted(beacon.deviceId) && !blockStore.isBlocked(beacon.deviceId))
            },
            hiddenTargets = {
                hiddenBeaconTargets(trustStore.all(), id, blockStore::isBlocked) { beaconBook.get(it)?.senderIp }
            },
        )
        _discoveryRunning.value = true
        true
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        log("discovery couldn't start: ${e.message}")
        false
    }

    private fun onBeacon(beacon: Discovery.Beacon) {
        if (beacon.deviceId == _ownDeviceId.value) return // our own broadcast, looped back
        val trusted = trustStore.isTrusted(beacon.deviceId)
        // Anyone on the network can make up device ids: the book is bounded,
        // and past that a stranger's beacon is simply not kept.
        val recorded = beaconBook.record(beacon, ::isProtected)
        if (recorded == BeaconBook.Recorded.Rejected) return
        // Memory only, trusted or not: a beacon is unauthenticated, so its
        // name must never be written to the trust store.
        peerNames.heardInBeacon(beacon.deviceId, beacon.name)
        // Only when something the list shows is new: this runs every 2 s per
        // peer, and a flood of forged beacons must not rebuild the list per packet.
        if (recorded == BeaconBook.Recorded.Changed) refreshDevices()

        // A blocked device stays on the list (so it can be unblocked), and
        // that is all: no passcode auto-trust, no dial, no pairing.
        if (blockStore.isBlocked(beacon.deviceId)) return

        // Nothing to launch for a beacon that asks nothing of us.
        val wantsTrust = beacon.proof != null && !trusted
        val wantsDial = dialsOnBeacon(trusted, syncManager.isConnected(beacon.deviceId))
        if (!wantsTrust && !wantsDial) return
        scope.launch {
            // Each on its own: a Keystore failure checking a passcode proof is no
            // reason not to connect to a device that is already trusted.
            step("checking a beacon's passcode proof") { maybeAutoTrustViaPassphrase(beacon) }
            step("connecting to a device") { maybeAutoConnect(beacon) }
        }
    }

    /** Trusted or connected: kept in the beacon book however quiet it goes. */
    private fun isProtected(deviceId: String): Boolean =
        trustStore.isTrusted(deviceId) || syncManager.isConnected(deviceId)

    /** Forgets the discovered-only devices that went quiet. True if the list changed. */
    private fun pruneBeacons(): Boolean {
        val gone = beaconBook.prune(::isProtected)
        gone.forEach(peerNames::forgetBeacon)
        return gone.isNotEmpty()
    }

    /**
     * The peer proved knowledge of the same passcode, so trust it without any
     * QR scan - the same thing the daemon does in its own PeerDiscovered
     * handler.
     */
    private suspend fun maybeAutoTrustViaPassphrase(beacon: Discovery.Beacon) {
        val proof = beacon.proof ?: return
        if (!_autoConnect.value) return // off: as if no passcode were set
        if (trustStore.isTrusted(beacon.deviceId)) return
        if (blockStore.isBlocked(beacon.deviceId)) return // a blocked device is never auto-trusted
        val key = withContext(Dispatchers.IO) { passphraseKeyStore.key() } ?: return
        if (!passphraseKeyStore.verifyProof(key, beacon.deviceId, proof)) return
        log("auto-trusting ${shortIdOf(beacon.deviceId)} (shared passcode)")
        // No name - the proof vouches for the device id, not for whatever
        // label rode along with it. The connection that follows stores its
        // handshake's name once it proves its session (rememberProvenName).
        trustStore.trust(beacon.deviceId, beacon.address)
        refreshDevices()
    }

    /** The best name we have for a peer, from its trust record or from this session. */
    private fun knownNameOf(deviceId: String): String? =
        peerNames.display(deviceId, trustStore.all().firstOrNull { it.publicKey == deviceId }?.name)

    /** Connect to an already-trusted device the moment its beacon is heard. */
    private suspend fun maybeAutoConnect(beacon: Discovery.Beacon) {
        if (syncManager.isConnected(beacon.deviceId)) {
            dialFallback.connected(beacon.deviceId)
            return
        }
        if (blockStore.isBlocked(beacon.deviceId)) return
        if (!connectingTo.add(beacon.deviceId)) return
        try {
            if (!trustStore.isTrusted(beacon.deviceId)) return
            // The other device should dial; if it has not after a while it does not trust
            // this one, and the dial from here is what asks it (see DialFallback).
            if (losesTieBreaker(beacon.deviceId) && !dialFallback.due(beacon.deviceId)) return
            connectToAddress(beacon.senderIp, beacon.tcpPort, DialOrigin.Automatic(beacon.deviceId))
        } finally {
            connectingTo.remove(beacon.deviceId)
        }
    }

    /**
     * Only the LARGER-public-key side dials, so two devices that hear each
     * other don't open two connections at once: this is true - don't dial,
     * wait to be dialled - for a peer whose key is larger than or equal to
     * ours.
     *
     * Kotlin's String.compareTo is ordinal over UTF-16 code units, matching
     * the HarmonyOS side's JS comparison and the Windows daemon's
     * string.CompareOrdinal (which dials when the OTHER key is smaller, that
     * is when its own is larger) exactly. Keep it ordinal: the daemon used to
     * use culture-sensitive String.CompareTo, which orders some key pairs the
     * other way around (ICU sorts 'k' before 'Q'), and against it either both
     * sides dialled or neither did.
     */
    private fun losesTieBreaker(peerDeviceId: String): Boolean =
        peerDeviceId >= _ownDeviceId.value

    // ---- TCP --------------------------------------------------------------

    private fun startTcpServer() {
        acceptJob?.cancel()
        acceptJob = scope.launch(Dispatchers.IO) { serveTcp() }
    }

    /**
     * Keeps a listener bound for as long as the engine runs. A port that is
     * taken, or a listener that dies, is not the end: it is shown as
     * [serverFault] and bound again after a growing pause - before, the one
     * failed bind was logged once and the app sat there not accepting a
     * connection, looking healthy.
     */
    private suspend fun serveTcp() {
        var pause = BIND_RETRY_MIN_MS
        while (currentCoroutineContext().isActive) {
            val server = try {
                bindServer()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log("TCP server can't start: ${describeError(e)} - retrying in ${pause / 1000}s")
                setFault(
                    FAULT_LISTENER,
                    "Port ${Protocol.TCP_PORT} isn't available (${e.message ?: e.javaClass.simpleName}). Retrying.",
                )
                delay(pause)
                pause = (pause * 2).coerceAtMost(BIND_RETRY_MAX_MS)
                continue
            }
            serverSocket = server
            pause = BIND_RETRY_MIN_MS
            setFault(FAULT_LISTENER, null)
            acceptLoop(server)
            // Only here when the listener closed or keeps failing: bind afresh.
            runCatching { server.close() }
            serverSocket = null
            setFault(FAULT_LISTENER, "Other devices can't connect. Restarting.")
            delay(BIND_RETRY_MIN_MS)
        }
    }

    private fun bindServer(): ServerSocket {
        val server = ServerSocket()
        try {
            server.reuseAddress = true
            server.bind(InetSocketAddress(Protocol.TCP_PORT))
        } catch (e: Throwable) {
            runCatching { server.close() } // an unbound socket still holds a file descriptor
            throw e
        }
        return server
    }

    /** Accepts until the socket closes, or keeps failing - and never faster than errors can be waited out. */
    private suspend fun acceptLoop(server: ServerSocket) {
        var failures = 0
        while (currentCoroutineContext().isActive) {
            val socket = try {
                server.accept()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (server.isClosed) return
                failures++
                if (failures >= MAX_ACCEPT_FAILURES) {
                    log("TCP accept keeps failing (${describeError(e)}) - restarting the listener")
                    return
                }
                // E.g. out of file descriptors: a persistent error, not a
                // moment to spin on.
                delay((ACCEPT_ERROR_PAUSE_MS * failures).coerceAtMost(ACCEPT_ERROR_PAUSE_MAX_MS))
                continue
            }
            failures = 0
            admit(socket)
        }
    }

    private val dropLock = Any()
    private var droppedConnections = 0
    private var lastDropLogAt = 0L

    /**
     * A connection from nobody we know yet: it gets a thread, an EC key pair
     * and a Keystore signature before the handshake says who it is, so only
     * a few at a time, and not many from one address. The rest are closed
     * unread - an extra one is a peer that will redial, or a flood.
     */
    private fun admit(socket: Socket) {
        val source = socket.inetAddress?.hostAddress.orEmpty()
        if (!handshakeGate.tryEnter(source)) {
            closeQuietly(socket)
            noteTurnedAway()
            return
        }
        scope.launch(Dispatchers.IO) {
            try {
                acceptConnection(socket)
            } catch (e: CancellationException) {
                closeQuietly(socket)
                throw e
            } catch (e: Throwable) {
                // One connection's failure is that connection's.
                closeQuietly(socket)
                log("an incoming connection failed: ${describeError(e)}")
            } finally {
                handshakeGate.leave()
            }
        }
    }

    /** One line per half minute, not one per connection: a flood must not flood the log too. */
    private fun noteTurnedAway() {
        synchronized(dropLock) {
            droppedConnections++
            val now = System.currentTimeMillis()
            if (now - lastDropLogAt >= DROP_LOG_INTERVAL_MS) {
                log("turned away $droppedConnections connection(s): too many at once")
                droppedConnections = 0
                lastDropLogAt = now
            }
        }
    }

    private fun closeQuietly(socket: Socket) {
        try {
            socket.close()
        } catch (e: Exception) {
            // already closed - fine
        }
    }

    private suspend fun acceptConnection(socket: Socket) {
        // Captured BEFORE the handshake: without an address for whoever just
        // dialled us, a device that only ever gets dialled could never
        // reconnect off-LAN on its own, only ever be reconnected to.
        val remoteAddress = socket.inetAddress?.hostAddress
        val conn = PeerConnection.create(
            socket = socket,
            identity = identity,
            trustStore = trustStore,
            passphraseKeyStore = passphraseKeyStore,
            useProof = _autoConnect.value,
            ownName = ownName(),
            isBlocked = blockStore,
            acceptsStrangers = visibility::visibleToStrangers,
        ) ?: return
        handleNewConnection(conn, remoteAddress, inbound = true)
    }

    /**
     * Returns whether a connection was established - not whether pairing
     * succeeded. Runs to the end even if the caller is cancelled meanwhile
     * (its Activity recreated during pairing, say): the connect and the
     * handshake block in socket calls a cancellation can't interrupt, and a
     * connection finished after its caller was cancelled would be dropped
     * with its socket still open. [origin] says who asked for the dial: an
     * automatic one answered by a stranger ends quietly (see [DialOrigin]).
     */
    private suspend fun connectToAddress(address: String, port: Int, origin: DialOrigin): Boolean =
        withContext(Dispatchers.IO + NonCancellable) {
            val socket = Socket()
            try {
                // An explicit short timeout matters on targetSdk 37: when
                // ACCESS_LOCAL_NETWORK is denied, a LAN connect doesn't fail,
                // it HANGS. The default would park this coroutine for minutes.
                socket.connect(InetSocketAddress(address, port), CONNECT_TIMEOUT_MS)
            } catch (e: Throwable) {
                closeQuietly(socket)
                return@withContext false
            }
            val conn = try {
                PeerConnection.create(
                    socket = socket,
                    identity = identity,
                    trustStore = trustStore,
                    passphraseKeyStore = passphraseKeyStore,
                    useProof = _autoConnect.value,
                    ownName = ownName(),
                    isBlocked = blockStore,
                )
            } catch (e: Throwable) {
                closeQuietly(socket)
                null
            } ?: return@withContext false
            if (!keepsAnswer(conn, address, origin)) return@withContext false
            handleNewConnection(conn, address, inbound = false)
            true
        }

    /**
     * False when a stranger answered an automatic dial meant for another
     * device - an address DHCP has handed on - and was closed: it never asked
     * to pair, so no request, prompt or notification. Either way a wrong
     * answer means the expected device's cached address is no longer its own.
     */
    private fun keepsAnswer(conn: PeerConnection, address: String, origin: DialOrigin): Boolean {
        if (origin !is DialOrigin.Automatic || !origin.wrongAnswer(conn.peerDeviceId)) return true
        return try {
            trustStore.forgetAddress(origin.expectedId, address)
            val answer = origin.judge(conn.peerDeviceId, trustStore.isTrusted(conn.peerDeviceId))
            val who = "$address answered as ${shortIdOf(conn.peerDeviceId)}, not ${shortIdOf(origin.expectedId)}"
            if (answer == DialAnswer.Keep) {
                log("$who - a trusted device, kept")
                true
            } else {
                conn.close("not the device dialled")
                log("$who - closed it and cleared that stale address")
                false
            }
        } catch (e: Throwable) {
            conn.close("couldn't be checked")
            log("couldn't check who answered at $address: ${describeError(e)}")
            false
        }
    }

    /**
     * The single funnel for every freshly created connection, whichever of
     * the three paths made it (incoming TCP, beacon dial, manual address).
     * Whatever goes wrong inside ends that connection - closed, not leaked.
     * [inbound] is whether the peer dialled us, rather than this device.
     */
    private fun handleNewConnection(conn: PeerConnection, address: String?, inbound: Boolean) {
        try {
            setUpConnection(conn, address, inbound)
        } catch (e: Throwable) {
            conn.close("couldn't be set up")
            forgetUnprovenName(conn)
            log("couldn't set up a connection: ${describeError(e)}")
        }
    }

    private fun setUpConnection(conn: PeerConnection, address: String?, inbound: Boolean) {
        // Blocked after the handshake began and before it got here: refused,
        // however it got this far.
        if (blockStore.isBlocked(conn.peerDeviceId)) {
            conn.close("blocked")
            return
        }
        // Shown right away, but stored only once proven - see rememberProvenName.
        peerNames.heardInHandshake(conn.peerDeviceId, conn.peerName)
        if (!conn.wasAlreadyTrusted) {
            // Hidden since the handshake let it in: closed without a word. Not
            // told "unpair" - it may be the user's own new device, already
            // trusting this one, whose request should come through the moment
            // the pairing screen opens.
            if (inbound && !visibility.visibleToStrangers()) {
                conn.close("not discoverable")
                forgetUnprovenName(conn)
                return
            }
            // Ignored, or removed, a little while ago: no new prompt for it (see
            // RequestQuiet). One that was removed is told so again - it may not have
            // heard the first time.
            val quiet = requestQuiet.state(conn.peerDeviceId)
            if (quiet != RequestQuiet.State.NotQuiet) {
                log("a pairing request from ${shortIdOf(conn.peerDeviceId)} was held back - it was ignored or removed a while ago")
                if (quiet == RequestQuiet.State.Removed) {
                    // Told once: after that a request from it - the user trusting this
                    // device from there - is a real one.
                    requestQuiet.release(conn.peerDeviceId)
                    scope.launch { syncManager.unpairAndClose(conn, "removed") }
                } else {
                    conn.close("request held back")
                }
                forgetUnprovenName(conn)
                return
            }
            // Checked and set together: two untrusted connections arriving at
            // once could both pass a bare check, and the second would
            // replace - and orphan, socket open - the first.
            val request = PairingRequest(
                conn.peerDeviceId,
                address,
                // Handshake name first; a beacon's only for display. The
                // prompt shows the id and address beside it either way.
                peerNames.display(conn.peerDeviceId, null),
            )
            val parked = synchronized(pairingLock) {
                when {
                    // Asked again under the lock: the check above is outside it, and
                    // a device turning hidden in between runs abandonPairingRequest
                    // before anything is parked, so it would miss this one and leave
                    // its prompt up. Hiding writes the visibility before it takes
                    // this lock, so one side or the other always sees the other.
                    inbound && !visibility.visibleToStrangers() -> PairingPark.Hidden
                    _pairingRequest.value != null -> PairingPark.Busy
                    else -> {
                        pendingPairingConnection = conn
                        pendingPairingSince = System.currentTimeMillis()
                        _pairingRequest.value = request
                        PairingPark.Parked
                    }
                }
            }
            when (parked) {
                // The app's own dialog shows from the state above; this is for
                // when nobody is looking at the app (a notification).
                PairingPark.Parked -> alert { requested(request) }
                // Closed as the early check does, and for the same reason: no unpair.
                PairingPark.Hidden -> {
                    conn.close("not discoverable")
                    forgetUnprovenName(conn)
                }
                // Already prompting for a different candidate. Don't juggle
                // two - whoever came second just doesn't pair this round.
                PairingPark.Busy -> {
                    conn.close("another pairing request is open")
                    forgetUnprovenName(conn)
                }
            }
            return
        }

        // Trust first when this very handshake's passcode proof is what
        // established it: a link is only ever served while its peer is in the
        // trust store (see SyncManager), and registering first would leave a
        // moment in which it isn't. A failure to write it must not stop the
        // link being registered, though - that one would just be refused.
        if (conn.newlyTrustedViaPassphrase) {
            try {
                trustStore.trust(conn.peerDeviceId, address)
            } catch (e: Exception) {
                log("couldn't store the trust record: ${e.message}")
            }
        }
        // Registered before the log line and the rest below: those are
        // conveniences; starting the read loop is not. In the other order,
        // one throw leaves the link unregistered and unlistened while the
        // peer redials every two seconds forever. It also closes the loser
        // when a second connection to the same peer got here first.
        syncManager.registerConnection(conn)

        (conn.remoteAddress ?: address)?.let { connectionAddresses[conn.peerDeviceId] = it }
        if (conn.newlyTrustedViaPassphrase) {
            // The read loop is already running, so the session may have been
            // proven before this record existed to take the name.
            if (conn.isSessionProven) rememberProvenName(conn)
            log("auto-paired via passcode: ${shortIdOf(conn.peerDeviceId)}")
        } else {
            // Already trusted, but we may have just learned a real address -
            // back-fill it. This is what repairs a trust record written before
            // the accept path captured addresses at all, which would otherwise
            // be permanently stuck with nothing to dial off-LAN.
            if (address != null) trustStore.trust(conn.peerDeviceId, address)
            log("connected: ${shortIdOf(conn.peerDeviceId)}")
        }
        refreshDevices()
    }

    /**
     * Stores [conn]'s handshake name once its session is proven - its first
     * envelope decrypted - and never before. The handshake signature covers
     * only the ephemeral key, so a recorded handshake of a trusted device
     * replays with any DeviceName, but a replayer never gets this far - not
     * even by echoing our own lines (PeerConnection's EchoGuard). This
     * connection's own name, not PeerNames' latest, which may be from a
     * handshake that proved nothing. It's what picks up a trusted peer that
     * has been renamed since we last heard from it, and fills in the name a
     * new pairing was stored without. Never adds a device.
     */
    private fun rememberProvenName(conn: PeerLink) {
        if (trustStore.rememberName(conn.peerDeviceId, conn.peerName)) refreshDevices()
    }

    /**
     * The other half of [rememberProvenName]: a connection that ends - or is
     * turned away - without proving its session takes its handshake's name
     * off the screen with it. Otherwise a replayed handshake would leave its
     * name on a device that has none stored, ahead of anything its beacons say.
     */
    private fun forgetUnprovenName(conn: PeerLink) {
        if (conn.isSessionProven) return
        if (peerNames.forgetHandshake(conn.peerDeviceId, conn.peerName)) refreshDevices()
    }

    /**
     * Trust: the answer to the dialog's (and the notification's) Trust.
     * [expecting] is the id the answer was given FOR - a notification's
     * button names the request it was posted for, so one that outlived its
     * request can't trust whoever asked next.
     */
    fun acceptPairing(expecting: String? = null) {
        val (conn, request) = synchronized(pairingLock) {
            val pending = pendingPairingConnection ?: return // nothing waiting: nothing to accept
            if (expecting != null && !sameDeviceId(pending.peerDeviceId, expecting)) return
            val prompt = _pairingRequest.value
            pendingPairingConnection = null
            _pairingRequest.value = null
            pending to prompt
        }
        alert { resolved() }
        // No name yet, whatever the prompt showed: this connection's is
        // stored once its session is proven (rememberProvenName).
        trustStore.trust(conn.peerDeviceId, request?.address)
        conn.remoteAddress?.let { connectionAddresses[conn.peerDeviceId] = it }
        log("paired: ${shortIdOf(conn.peerDeviceId)}")
        syncManager.registerConnection(conn)
        refreshDevices()
    }

    /**
     * Ignore: closes the waiting connection and nothing else. Nothing is
     * remembered - the device can ask again, which is what separates this
     * from blocking it (see [blockDevice]). Safe to call with nothing
     * pending: it then does nothing. [expecting] is as for [acceptPairing].
     */
    fun rejectPairing(expecting: String? = null, expired: Boolean = false) {
        val conn = synchronized(pairingLock) {
            val pending = pendingPairingConnection
            if (pending != null && expecting != null && !sameDeviceId(pending.peerDeviceId, expecting)) return
            pendingPairingConnection = null
            _pairingRequest.value = null
            pending
        }
        if (conn != null) {
            // Not for one that only expired: nobody refused it, and a later request is a fresh one.
            if (!expired) requestQuiet.quiet(conn.peerDeviceId, RequestQuiet.AFTER_IGNORED_MS)
            if (expired) {
                conn.close("pairing ignored")
            } else {
                // Told too: if it trusts this device, that was never going to become a
                // pairing, and it can stop asking (its SyncManager.onUnpaired).
                scope.launch { syncManager.unpairAndClose(conn, "pairing ignored") }
            }
            forgetUnprovenName(conn) // never listened, so never proven
        }
        alert { resolved() }
    }

    /**
     * Ignores a request nobody answered for [PAIRING_REQUEST_TTL_MS]. A
     * request can now come from any device on the network at any time, and
     * only one is held at once (a second is turned away while it waits), so
     * without this one unanswered request would keep every later one out -
     * a stranger's, or the user's own new device's - until somebody opened
     * the app and dealt with it. Its notification times out at the same moment.
     */
    private fun expireStalePairingRequest() {
        val stale = synchronized(pairingLock) {
            pendingPairingConnection != null &&
                System.currentTimeMillis() - pendingPairingSince > PAIRING_REQUEST_TTL_MS
        }
        if (!stale) return
        log("a pairing request went unanswered and was ignored")
        rejectPairing(expired = true)
    }

    /**
     * Drops a request whose device has hung up - one that dialled this
     * device by mistake and closed on finding it a stranger - so its prompt
     * and notification don't outlive it. Checked under the pairing lock: no
     * Trust can start the read loop on that socket mid-check.
     */
    private fun dropHungUpPairingRequest() {
        val gone = synchronized(pairingLock) {
            pendingPairingConnection?.takeIf { it.peerHungUpWhileWaiting() }?.peerDeviceId
        } ?: return
        log("a pairing request was dropped - ${shortIdOf(gone)} hung up")
        rejectPairing(expecting = gone, expired = true)
    }

    /** Runs [action] on the alerts, if any: a notification that can't be posted must never break pairing. */
    private fun alert(action: PairingAlerts.() -> Unit) {
        val alerts = pairingAlerts ?: return
        try {
            alerts.action()
        } catch (e: Throwable) {
            log("couldn't show the pairing notification: ${describeError(e)}")
        }
    }

    /**
     * Dials trusted peers whose only known address is a cached one - e.g. a
     * Tailscale IP - since no LAN beacon will ever arrive from them.
     */
    private suspend fun reconnectOffLanPeers() {
        val own = _ownDeviceId.value
        if (own.isEmpty()) return
        for (device in trustStore.withAddress()) {
            val address = device.address ?: continue
            if (device.publicKey == own) continue
            if (syncManager.isConnected(device.publicKey)) continue
            if (losesTieBreaker(device.publicKey)) continue
            if (!connectingTo.add(device.publicKey)) continue
            try {
                // A cached address is whatever the peer ADVERTISES for itself,
                // which is its Tailscale IP when it has one - useless if
                // Tailscale isn't up on THIS device. Any LAN address we've
                // actually heard a beacon from is both likelier to work and
                // cheaper, so it goes first.
                for (candidate in addressCandidatesFor(device.publicKey, address)) {
                    if (connectToAddress(candidate, Protocol.TCP_PORT, DialOrigin.Automatic(device.publicKey))) break
                }
            } finally {
                connectingTo.remove(device.publicKey)
            }
        }
    }

    private fun addressCandidatesFor(deviceId: String, advertised: String?): List<String> {
        val candidates = LinkedHashSet<String>()
        beaconBook.get(deviceId)?.senderIp?.takeIf { it.isNotEmpty() }?.let(candidates::add)
        advertised?.takeIf { it.isNotEmpty() }?.let(candidates::add)
        return candidates.toList()
    }

    // ---- pairing ----------------------------------------------------------

    /**
     * Ends every quiet time (see [RequestQuiet]), for when the Pairing screen
     * opens: somebody is expecting requests now, so no device stays held back.
     */
    fun clearRequestQuiet() {
        requestQuiet.clear()
    }

    /**
     * Writes the mode [visibility] was built with when nothing (or something
     * unknown) was stored, so the value read later is the one shown. The mode
     * itself is already live from construction.
     */
    private fun storeDiscoverability() {
        val mode = visibility.mode.value
        if (deviceSettings.discoverability != mode.stored) deviceSettings.discoverability = mode.stored
    }

    fun setDiscoverability(mode: Discoverability) {
        deviceSettings.discoverability = mode.stored
        if (visibility.setMode(mode)) abandonPairingRequest()
    }

    /**
     * Whether the pairing screen is showing, with the app in front: When
     * pairing is visible only then. MainActivity reports it, closing it when
     * the app leaves the screen.
     */
    fun setPairingScreenShowing(showing: Boolean) {
        if (visibility.setPairingScreenShowing(showing)) abandonPairingRequest()
    }

    /**
     * Just hidden from strangers: a request still waiting is dropped as if it
     * had expired - closed quietly, its dialog and notification gone. Hidden
     * means not taking requests, and an answer given later would be to a
     * device that may well be gone.
     *
     * A request on a connection this device dialled goes too, though hiding
     * is about strangers dialling in and outbound dials are never gated: the
     * spec says any pending request is closed on turning hidden, the Windows
     * side does the same, and the prompt looks no different either way.
     * Dialling again brings it back.
     */
    private fun abandonPairingRequest() {
        if (synchronized(pairingLock) { pendingPairingConnection == null }) return
        log("a pairing request was dropped - this device is no longer discoverable")
        rejectPairing(expired = true)
    }

    fun pairingPayload(): String =
        PairingInfo(_ownDeviceId.value, _tailscaleIp.value.takeIf { it.isNotEmpty() }, ownName()).toJson()

    /**
     * The name that goes on the wire - beacon, handshake and pairing code:
     * the override if one is set, else what the phone calls itself. Read
     * fresh each time, so a rename takes effect from the next beacon and the
     * next handshake without restarting anything.
     */
    private fun ownName(): String? =
        Protocol.normalizeDeviceName(_deviceNameOverride.value.ifBlank { _defaultDeviceName.value })

    /**
     * Dials a scanned or typed-in peer. Deliberately never writes trust by
     * itself: it only finds the other device's address, and the normal
     * trust/ignore prompt decides. The other device asks its owner, and the
     * connection only completes once both have trusted each other - so
     * possessing someone's code can't unilaterally trust them.
     *
     * Safe against the caller going away mid-way (see [connectToAddress]).
     */
    suspend fun pairWith(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return "Enter an address or pairing info."
        // The user asked to pair: nothing is held back from this.
        requestQuiet.clear()

        val info = PairingInfo.parse(trimmed)
        if (info != null) {
            // The full {PublicKey,Address} JSON another device's pairing
            // screen shows/copies - if this is our own, or genuinely
            // carries no address (LAN-only device, meant to be found via
            // its beacon instead), there's nothing to dial.
            if (info.publicKey == _ownDeviceId.value) return "That's this device's own pairing info."
            if (blockStore.isBlocked(info.publicKey)) return "That device is blocked. Unblock it first."
            val candidates = addressCandidatesFor(info.publicKey, info.address)
            if (candidates.isEmpty()) {
                // The id beside the name: a code's name is self-claimed.
                val who = info.name?.let { "$it (${shortIdOf(info.publicKey)})" } ?: shortIdOf(info.publicKey)
                return "$who has no address. Trust it in Devices if it's on this network."
            }
            for (candidate in candidates) {
                if (connectToAddress(candidate, Protocol.TCP_PORT, DialOrigin.User)) {
                    return "Reached $candidate. Accept on both devices."
                }
            }
            return "Couldn't reach ${candidates.joinToString(", ")}."
        }

        // Not JSON - PairScreen's own hint text invites "just its IP
        // address if it's reachable", so treat the raw input AS that
        // address directly rather than (as this used to) silently
        // misreading it as a bare device key with nowhere to dial.
        if (connectToAddress(trimmed, Protocol.TCP_PORT, DialOrigin.User)) {
            return "Reached $trimmed. Accept on both devices."
        }
        return "Couldn't reach $trimmed."
    }

    /** False when nothing was stored: a blank passcode, or a Clear or newer Set overtook it. */
    suspend fun setPassphrase(passphrase: String): Boolean = withContext(Dispatchers.Default) {
        if (passphrase.isBlank()) return@withContext false
        val generation = synchronized(passphraseStateLock) {
            derivationsInFlight++
            _passphraseBusy.value = true
            ++passphraseGeneration
        }
        try {
            // 210,000 HMAC rounds - never on the main thread. Trimmed like
            // HarmonyOS and Windows do, so a stray space on one device can't
            // silently derive a different key.
            val key = passphraseKeyStore.deriveKey(passphrase.trim())
            // Saved and refreshed together even when the caller is cancelled
            // meanwhile - its activity recreated by a rotation mid-derivation.
            // Otherwise the key would be stored while the Me screen and the
            // beacons' proof still showed the old passcode, or none.
            withContext(NonCancellable) {
                val stored = synchronized(passphraseStateLock) {
                    (generation == passphraseGeneration).also { current ->
                        if (current) passphraseKeyStore.saveKey(key)
                    }
                }
                if (stored) refreshPassphraseState()
                stored
            }
        } finally {
            synchronized(passphraseStateLock) {
                derivationsInFlight--
                _passphraseBusy.value = derivationsInFlight > 0
            }
        }
    }

    fun clearPassphrase() {
        synchronized(passphraseStateLock) {
            passphraseGeneration++ // any Set still deriving is now stale
            passphraseKeyStore.clearPassphrase()
            // Nothing left to connect with: the switch must not read On.
            deviceSettings.autoConnect = false
        }
        scope.launch { refreshPassphraseState() }
    }

    /**
     * Turns Auto connect on or off. On with no passcode stored stays off: the
     * page asks for a passcode first (see [setPassphrase]).
     */
    fun setAutoConnect(on: Boolean) {
        synchronized(passphraseStateLock) {
            deviceSettings.autoConnect = on && passphraseKeyStore.hasPassphrase()
        }
        scope.launch { refreshPassphraseState() }
    }

    private suspend fun refreshPassphraseState() = withContext(Dispatchers.IO) {
        // One at a time, each reading the store afresh: otherwise the refresh
        // after a Set, still holding the key it read, could finish after the
        // Clear's and put the old proof back into the beacons.
        synchronized(passphraseStateLock) {
            val has = passphraseKeyStore.hasPassphrase()
            _hasPassphrase.value = has
            // First run of a build with the switch: on if a passcode is stored, even one the Keystore
            // won't unwrap on this run - usesPassphrase still keeps the proof off until it does.
            val stored = deviceSettings.autoConnect
            val on = AutoConnect.resolve(stored, has, passphraseKeyStore.hasStoredKey())
            if (stored == null) deviceSettings.autoConnect = on
            _autoConnect.value = on
            val id = _ownDeviceId.value
            cachedProof = if (AutoConnect.usesPassphrase(on, has) && id.isNotEmpty()) {
                passphraseKeyStore.key()?.let { passphraseKeyStore.computeProof(it, id) }
            } else {
                null
            }
        }
    }

    /**
     * The saved Tailscale address, if it is still a usable one: an IPv4
     * address. An earlier build took any text, and anything with a ':' in it
     * would shift every field after it in this device's beacon.
     */
    private fun loadTailscaleIp() {
        val stored = deviceSettings.tailscaleIp
        val valid = Ipv4.normalize(stored)
        if (stored.isNotEmpty() && valid == null) {
            log("the saved Tailscale address isn't an IPv4 address - not using it")
            deviceSettings.tailscaleIp = ""
        }
        _tailscaleIp.value = valid.orEmpty()
    }

    /**
     * Saves the address this device advertises for off-LAN reconnects. It goes
     * out in every beacon and in the pairing code, so only an IPv4 address is
     * accepted (IPv6 would need an encoding the other platforms don't have);
     * anything else is refused and the previous value kept. Blank clears it.
     */
    fun saveTailscaleIp(ip: String): Boolean {
        val trimmed = ip.trim()
        if (trimmed.isEmpty()) {
            deviceSettings.tailscaleIp = ""
            _tailscaleIp.value = ""
            return true
        }
        val valid = Ipv4.normalize(trimmed)
        if (valid == null) {
            log("Tailscale address not saved: not an IPv4 address")
            showToast("Enter an IPv4 address, like 100.64.0.1.")
            return false
        }
        deviceSettings.tailscaleIp = valid
        _tailscaleIp.value = valid
        return true
    }

    /** Blank clears the override, and the phone's own name is used again. */
    fun saveDeviceName(name: String) {
        // Stored already capped, so the field shows exactly what peers will.
        val normalized = Protocol.normalizeDeviceName(name).orEmpty()
        deviceSettings.deviceNameOverride = normalized
        _deviceNameOverride.value = normalized
    }

    fun trustDevice(deviceId: String) {
        if (blockStore.isBlocked(deviceId)) {
            showToast("That device is blocked. Unblock it first.")
            return
        }
        requestQuiet.release(deviceId) // the user asked for it
        val beacon = beaconBook.get(deviceId)
        // Nameless until a connection to it proves its session.
        trustStore.trust(deviceId, beacon?.senderIp)
        refreshDevices()
        scope.launch { beacon?.let { connectToAddress(it.senderIp, it.tcpPort, DialOrigin.User) } }
    }

    /** No longer paired: its trust goes, and what it deleted while it kept 25 items with it. */
    private fun forgetTrust(deviceId: String) {
        trustStore.untrust(deviceId)
        historyFloors.drop(deviceId)
    }

    fun untrustDevice(deviceId: String) {
        forgetTrust(deviceId)
        // Still trusted at the other end, it redials, and each connection used to be
        // a new request here: quiet for a while (see RequestQuiet).
        // And its link with it: a removed device must not keep receiving what
        // is copied here, asking for files, or showing as connected. It is told it
        // was removed first, so it drops this device too and stops redialling. One that
        // is not connected cannot be told now: it is told when it next connects (see
        // RequestQuiet, which holds back its request until then).
        if (syncManager.isConnected(deviceId)) {
            syncManager.unpair(deviceId)
        } else {
            requestQuiet.quiet(deviceId, RequestQuiet.AFTER_REMOVED_MS, removed = true)
        }
        connectionAddresses.remove(deviceId)
        refreshDevices()
        // No toast: the device leaves "trusted" - or, if it is still beaconing,
        // comes back as "discovered" with a Trust button, which is the answer.
        log("untrusted ${shortIdOf(deviceId)}")
    }

    /**
     * Blocks a device: no pairing request from it is shown, it is never
     * dialled or auto-trusted, and a handshake from it is refused before
     * anything else is decided. A blocked device is not a trusted one, so
     * blocking also removes its trust and closes its link - it must stop
     * receiving what is copied here - and an open request from it goes too.
     *
     * Not the same as ignoring a request ([rejectPairing]), which remembers
     * nothing. It blocks this KEY only: a device that makes itself a new
     * identity is a new device.
     */
    fun blockDevice(deviceId: String) {
        val name = knownNameOf(deviceId) // before the trust record goes
        // Blocked first: the next handshake from it is refused from here on,
        // whatever the rest of this takes to finish.
        blockStore.block(deviceId, name)
        forgetTrust(deviceId)
        syncManager.close(deviceId, "blocked")
        connectionAddresses.remove(deviceId)
        rejectPairing(expecting = deviceId)
        refreshDevices()
        log("blocked ${shortIdOf(deviceId)}")
    }

    /** Lets a blocked device be heard again. It is not trusted again: it has to pair like any other. */
    fun unblockDevice(deviceId: String) {
        blockStore.unblock(deviceId)
        refreshDevices()
        log("unblocked ${shortIdOf(deviceId)}")
    }

    // ---- clipboard --------------------------------------------------------

    /**
     * Reads the system clipboard and syncs it. Only works while the app is in
     * the foreground - that is an Android 10+ platform rule, not a choice
     * here. Never throws: a failure is logged, not toasted.
     *
     * [quiet] is the automatic on-open capture, which also leaves alone what
     * it finds already synced in any way (see [classifyCapture]); a tap on
     * the paste button sends again what was deleted from the history meanwhile.
     */
    fun captureAndBroadcast(quiet: Boolean = false) {
        val auto = quiet
        scope.launch {
            clipboardLock.withLock {
                try {
                    // ClipLink's own clip, told without reading it: no notice that the clipboard was read either.
                    val lastWrite = clipboard.lastWrite
                    if (ownWriteVerdict(auto, clipboard.holdsOwnWrite()) { inHistory(lastWrite) } == CaptureVerdict.Already) {
                        return@withLock
                    }
                    val known = { prints: Set<String>, raws: Set<String> ->
                        ContentPrint.matches(clipboard.lastWrite, prints, raws) && (auto || inHistory(prints))
                    }
                    // On IO: a copied file is streamed into the FileStore right here.
                    when (val capture = withContext(Dispatchers.IO) { clipboard.capture(known) }) {
                        // Nothing on the clipboard, or nothing new on it ([Capture.Ours]):
                        // nothing to sync and nothing to say - a toast on every paste
                        // tap was noise. `quiet` is for the automatic on-open capture,
                        // whose failures are not worth interrupting for either.
                        null -> Unit
                        is Capture.Text -> broadcastText(capture.text, auto)
                        is Capture.Image -> broadcastImage(capture.pngBytes, auto)
                        is Capture.Payload -> broadcastFile(capture, auto)
                        Capture.Ours -> Unit
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    // A Keystore that won't sign, a disk that won't write, an
                    // image too big for the heap: this capture's problem only.
                    log("couldn't sync the clipboard: ${describeError(e)}")
                }
            }
        }
    }

    /**
     * Syncs what another app shared into ClipLink, or a file picked on the
     * Synced tab, exactly like something copied here: each file becomes a
     * "file" entry whose bytes wait in the FileStore for peers to ask for,
     * text a "text" entry. Nothing goes on this phone's own clipboard, and an
     * image stays the file it was - receivers preview image files anyway -
     * rather than being re-encoded as an inline PNG.
     *
     * [text] only counts when there are no [uris]: next to files it is a
     * caption, not the thing being shared.
     *
     * Runs on the engine's scope rather than the caller's, so a rotation or a
     * Back press can't abandon a copy halfway through. The caller should
     * still stay alive until [onDone] (called on the main thread): the read
     * grant for a shared URI only lasts as long as it does, and although
     * every URI is opened up front (see [ShareIntake.copyAll]), a visible
     * activity is also what keeps the process running a long copy.
     */
    fun shareIn(text: String?, uris: List<Uri>, onDone: (ShareOutcome) -> Unit): Job = scope.launch {
        // Always answered: the share screen stays up, invisible, until it is.
        val outcome = try {
            share(text, uris)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            log("share failed: ${describeError(e)}")
            ShareOutcome(failed = true)
        }
        withContext(Dispatchers.Main) { onDone(outcome) }
    }

    private suspend fun share(text: String?, uris: List<Uri>): ShareOutcome {
        resumeDiscoveryIfPaused()
        val taken = uris.take(ShareIntake.MAX_FILES)
        val copies = withContext(Dispatchers.IO) { shareIntake.copyAll(taken) }
        val stored = copies.filterIsInstance<ShareIntake.Copy.Stored>()
        val sharedText = text?.takeIf { uris.isEmpty() && it.isNotEmpty() }
        val outcome = ShareOutcome(
            files = stored.map { it.name },
            text = sharedText != null,
            unreadable = copies.count { it is ShareIntake.Copy.Unreadable },
            skipped = uris.size - taken.size,
        )
        if (stored.isEmpty() && sharedText == null) return outcome

        // A cold start via the share sheet gets here while start() may still
        // be creating the identity key - see readyOwnId.
        val ownId = readyOwnId()
        if (ownId == null) {
            stored.forEach { historyStore.releaseBlobIfUnused(it.hash) }
            return ShareOutcome(failed = true)
        }
        // What everyone has already: the newest entries, as many as this share has items. An item that is one
        // of them - the text that was just copied, captured and is now shared too, the photo the clipboard
        // already sent - is not signed again: the user's devices have it, which is what a share is for. Nor is
        // an item that is in this share twice. Anything else goes out, an older item shared again included.
        val itemCount = (if (sharedText != null) 1 else 0) + stored.size
        val held = newestEntries(historyStore.all(), itemCount).mapNotNullTo(HashSet()) { contentKeys.of(it) }
        val entries = mutableListOf<ClipboardEntry>()
        try {
            if (sharedText != null && held.add(ContentPrint.text(sharedText))) {
                entries += signDistinct(sharedText, ClipboardEntry.TYPE_TEXT, ownId, null)
            }
            for (file in stored) {
                if (ContentPrint.file(file.hash)?.let(held::add) == false) continue
                val payload = FilePayload(file.name, file.hash, file.size).toJson()
                entries += signDistinct(payload, ClipboardEntry.TYPE_FILE, ownId, entries.lastOrNull())
            }
        } catch (e: Exception) {
            // The keystore refused to sign: no entry will ever point at these
            // copies, so nothing else would ever delete them.
            stored.forEach { historyStore.releaseBlobIfUnused(it.hash) }
            throw e
        }
        // Deliberately not noted in the clipboard's record (ClipboardBridge.lastWrite): that tracks the
        // clipboard, and a share never touches it. Tagged as items copied together, so a receiver puts them
        // on its clipboard in one go (only the last ones a history holds - see EntryBatch.tags).
        if (entries.isNotEmpty()) syncManager.broadcastEntries(tagAsBatch(entries, HistoryStore.MAX_ITEMS))
        stored.forEach { syncManager.tryFulfillPendingEntry(it.hash) }
        refreshItems()
        log("shared ${entries.size} item(s) to ${syncManager.connectionCount} peer(s)")
        return outcome.copy(connected = syncManager.connectionCount)
    }

    /**
     * Signs, then signs again in the rare case the clock hasn't moved since
     * [previous]: two entries of one share must never share a timestamp.
     */
    private fun signDistinct(content: String, type: String, ownId: String, previous: ClipboardEntry?): ClipboardEntry {
        var entry = Signing.sign(identity, content, type, ownId)
        while (previous != null && entry.timestamp == previous.timestamp) {
            entry = Signing.sign(identity, content, type, ownId)
        }
        return entry
    }

    /**
     * This device's id, once start() has it - or null if it never comes. A
     * paste, the on-open capture or a share can all come first on a cold
     * start, and an entry signed with an empty id is shown as another
     * device's and dropped by every peer.
     */
    private suspend fun readyOwnId(): String? =
        withTimeoutOrNull(READY_TIMEOUT_MS) { _ownDeviceId.first { it.isNotEmpty() } }

    /**
     * Whether a capture with [prints] (and [rawHashes], see [ContentPrint.matches]) is new, by the capture
     * rules - see [classifyCapture]. When it is not, it is recorded as what the clipboard holds, and nothing
     * is sent.
     */
    private fun isNewCapture(auto: Boolean, prints: Set<String>, rawHashes: Set<String>): Boolean {
        val verdict = classifyCapture(auto, prints, rawHashes, clipboard.lastWrite, ::inHistory, ::inNewest)
        if (verdict == CaptureVerdict.Already) clipboard.noteCaptured(prints, sent = false)
        return verdict == CaptureVerdict.New
    }

    /** Whether an entry of the history has content with one of [prints]. */
    private fun inHistory(prints: Set<String>): Boolean =
        prints.isNotEmpty() && historyStore.all().any { contentKeys.of(it) in prints }

    /** Whether the newest entry of the history (or one tied with it) has content with one of [prints]. */
    private fun inNewest(prints: Set<String>): Boolean =
        prints.isNotEmpty() && newestEntries(historyStore.all()).any { contentKeys.of(it) in prints }

    private suspend fun broadcastText(text: String, auto: Boolean) {
        val prints = setOf(ContentPrint.text(text))
        if (!isNewCapture(auto, prints, setOf(ContentPrint.rawText(text)))) return
        // Gave up waiting for the id: before the capture is noted, so a later try works.
        val ownId = readyOwnId() ?: return
        // Signed BEFORE the capture is noted: a Keystore that refuses must leave
        // the clipboard unsynced, not marked as synced and never retried.
        val entry = Signing.sign(identity, text, ClipboardEntry.TYPE_TEXT, ownId)
        clipboard.noteCaptured(prints, sent = true)
        broadcast(entry)
        // No "Synced text." toast: the new card at the top of Synced is the answer.
    }

    private suspend fun broadcastImage(pngBytes: ByteArray, auto: Boolean) {
        val hash = FileStore.hashOf(pngBytes)
        val prints = setOf("i:$hash")
        if (!isNewCapture(auto, prints, setOf(hash))) return
        // Gave up waiting for the id: before the capture is noted, so a later try works.
        val ownId = readyOwnId() ?: return
        // Images travel inline as base64 in the entry itself, matching the
        // other two platforms - they are NOT sent through the file-chunk path.
        val content = B64.encode(pngBytes)
        val entry = Signing.sign(identity, content, ClipboardEntry.TYPE_IMAGE, ownId)
        clipboard.noteCaptured(prints, sent = true)
        broadcast(entry)
    }

    // A copy that goes no further here is left in the store for the next
    // start's sweep (FileStore.sweepUnreferenced) rather than deleted now: a
    // share of the same file may be about to record an entry for it.
    private suspend fun broadcastFile(file: Capture.Payload, auto: Boolean) {
        val hash = file.hash
        val prints = setOfNotNull(ContentPrint.file(hash))
        if (!isNewCapture(auto, prints, setOf(hash.lowercase()))) return
        // Gave up waiting for the id: before the capture is noted, so a later try works.
        val ownId = readyOwnId() ?: return
        // The bytes are in the store already (see ClipboardBridge.capture),
        // BEFORE the entry goes out: the receiver broadcasts a file_request
        // the instant it sees an entry it has no bytes for.
        val payload = FilePayload(file.fileName, hash, file.size).toJson()
        val entry = Signing.sign(identity, payload, ClipboardEntry.TYPE_FILE, ownId)
        clipboard.noteCaptured(prints, sent = true)
        broadcast(entry)
        syncManager.tryFulfillPendingEntry(hash)
    }

    private suspend fun broadcast(entry: ClipboardEntry) {
        syncManager.broadcastEntry(entry)
        refreshItems()
        log("sent ${entry.type} to ${syncManager.connectionCount} peer(s)")
    }

    private fun onEntryReceived(entry: ClipboardEntry) {
        refreshItems()
        log("received ${entry.type} from ${shortIdOf(entry.deviceId)}")
        // No toast for the copy: the item is in the list, and the system shows
        // its own note that the clipboard changed.
        if (deviceSettings.autoApply) applyReceived(entry)
    }

    /**
     * One of several entries copied together, stored: it goes on the clipboard with its group, in one
     * write, once the group is complete (see [batchCollector]) - or, when [batchCollector] has no use for it
     * (its group already went), it is only kept.
     */
    private fun onBatchMemberReceived(entry: ClipboardEntry) {
        refreshItems()
        log("received ${entry.type} from ${shortIdOf(entry.deviceId)}")
        if (deviceSettings.autoApply) batchCollector.add(entry)
    }

    /**
     * Queues [entry] for the clipboard - see [applyQueue]. Counted as a change
     * of the clipboard now, in arrival order (see ClipboardBridge.noteIncoming):
     * a file armed right after it must not look stale only because this
     * write, queued before it, landed after.
     */
    private fun applyReceived(entry: ClipboardEntry) = applyReceived(listOf(entry))

    /** [applyReceived] for a group copied together: one write, in the order given. */
    private fun applyReceived(group: List<ClipboardEntry>) {
        if (group.isEmpty()) return
        clipboard.noteIncoming()
        applyQueue.trySend(group)
    }

    /**
     * [applyQueue]'s consumer: each received item onto the clipboard, under
     * [clipboardLock]. Not one whose content the clipboard already holds as
     * far as ClipLink knows (what it last wrote or captured): that is an echo
     * - an older peer sending back what it was given - and putting it there
     * again would change nothing but the system's "copied" notice.
     */
    private suspend fun applyInOrder() {
        for (group in applyQueue) {
            val what = group.singleOrNull()?.type ?: "${group.size} items"
            try {
                clipboardLock.withLock {
                    withContext(Dispatchers.IO) {
                        val keys = group.map { contentKeys.of(it) }
                        if (keys.all { it != null && it in clipboard.lastWrite }) return@withContext
                        // A text over the ~1 MB a Binder transaction carries, a full disk, an evicted blob:
                        // the clipboard keeps what it had, and so does the record of it.
                        if (!clipboard.applyAll(group, counted = true)) log("couldn't put the received $what on the clipboard")
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log("couldn't put the received $what on the clipboard: ${describeError(e)}")
            }
        }
    }

    /**
     * A whole history_batch, applied: one rebuild of the list, one log line,
     * and the newest item on the clipboard - none of them per entry, so the
     * screen gets the batch in one update.
     */
    private fun onBatchReceived(batch: SyncManager.BatchApplied) {
        refreshItems()
        log("received ${batch.added.size} item(s) from ${shortIdOf(batch.from)}")
        if (deviceSettings.autoApply) batch.toApply?.let(::applyReceived)
    }

    /**
     * Notes the entries a batch added as one group (or as none, if it added
     * fewer than [GROUP_MIN_ITEMS]). When a history_head came first, they join
     * its group [headGroup] instead. Called with the history locked, before
     * the list can be rebuilt with them - see [HistoryStore.addAllNew].
     */
    private fun noteBatchGroup(added: List<ClipboardEntry>, headGroup: Long?) {
        if (headGroup == null) {
            batchGroups.recordBatch(added, System.currentTimeMillis())
        } else {
            batchGroups.complete(headGroup, added.map { it.deletionKey })
        }
    }

    /**
     * The newest entry of a history_batch that is still on its way, stored
     * from its history_head: when [expectedNew] items are coming, the list
     * shows their stack at once, with this one in front. Same rules as
     * [noteBatchGroup].
     */
    private fun noteHeadGroup(newest: ClipboardEntry, expectedNew: Int): Long? =
        batchGroups.provisional(newest.deletionKey, expectedNew, System.currentTimeMillis())

    /**
     * The answer to a request of a v2 sync, stored. The one with the sync's
     * convenience item starts the block (and, when more is coming, its stack
     * with the full count); the next answers join it. Same rules as
     * [noteBatchGroup]. Returns the group, to be given back with the next answer.
     */
    private fun noteSyncGroup(sync: SyncManager.SyncStored): Long? {
        val now = System.currentTimeMillis()
        val front = sync.front
        val others = sync.stored.filter { it !== front }.map { it.deletionKey }
        val group = sync.groupId
        return when {
            front != null -> batchGroups.recordSync(front.deletionKey, others, sync.expectedSize, now)
            group != null -> group.also { batchGroups.join(it, others) }
            // The convenience item never came: these are a block, with nothing in front of them.
            else -> batchGroups.recordBatch(sync.stored, now)
        }
    }

    /** Live items - copied here, or arrived on their own - each a block of one, above every earlier block. */
    private fun noteLive(stored: List<ClipboardEntry>) {
        val now = System.currentTimeMillis()
        // Oldest first: the newest of several arrives last, so it is on top.
        stored.sortedBy { DotNetTimestamp.canonical(it.timestamp) }.forEach { batchGroups.noteLive(it.deletionKey, now) }
    }

    /**
     * A stack was opened on the Synced tab: its items are ordinary cards from
     * now on, together right below the one that was in front.
     */
    fun expandGroup(groupId: Long) {
        // Marked here, in the order the user did it: a stack opened and put
        // back at once must not end up opened by two refreshes racing.
        if (!batchGroups.expand(groupId)) return
        scope.launch(Dispatchers.IO) {
            step("opening a stack") { refreshItems() }
        }
    }

    /**
     * A stack that was just opened was put back on the Synced tab (the finger
     * that opened it came back up before it was lifted): it is a stack again.
     */
    fun collapseGroup(groupId: Long) {
        if (!batchGroups.reclose(groupId)) return
        scope.launch(Dispatchers.IO) {
            step("closing a stack") { refreshItems() }
        }
    }

    /** A card's Copy: [item] onto the clipboard, as ClipLink's own clip. BLOCKING - for the IO dispatcher. */
    suspend fun applyToClipboard(item: SyncedItem): Boolean = clipboardLock.withLock { clipboard.apply(item.entry) }

    /**
     * [text] onto the clipboard as ClipLink's own clip (see ClipboardBridge.copyText): a device id, or a
     * selection copied out of an item. Under [clipboardLock] like every other write: a capture running at that
     * moment would otherwise record what it read over this, and a tap on Paste could then send the id out.
     */
    fun copyOwnText(text: String) {
        scope.launch {
            val copied = clipboardLock.withLock { clipboard.copyText(text) }
            if (!copied) log("couldn't copy a text to the clipboard")
        }
    }

    /**
     * Deletes an item for good - a peer's next history_batch won't bring it
     * back - and tells the peers that understand it (v2), which delete it
     * too. The clipboard is left exactly as it was. A card stands for every
     * entry with its content (see [foldTwins]), so they all go: the hidden
     * twin would otherwise show up in its place, as the item that came back.
     */
    fun deleteItem(item: SyncedItem) {
        // Off the caller's thread - the UI's - which a disk write doesn't belong on.
        scope.launch(Dispatchers.IO) {
            step("deleting an item") {
                val key = contentKeys.of(item.entry)
                val twins = historyStore.all().filter { key != null && contentKeys.of(it) == key }
                syncManager.deleteEntries((listOf(item.entry) + twins).distinctBy { it.deletionKey })
                refreshItems()
            }
        }
    }

    /** [deleteItem] for everything - the items stay deleted the same way. */
    fun clearHistory() {
        scope.launch(Dispatchers.IO) {
            step("clearing the history") {
                syncManager.clearHistory()
                batchGroups.clear()
                refreshItems()
            }
        }
    }

    // ---- derived state ----------------------------------------------------

    /**
     * Rebuilds [items] from the history. Serialised: it is called from the
     * network threads, the UI's and the engine's own, and two rebuilds
     * overlapping could publish the older snapshot last.
     */
    private fun refreshItems() {
        synchronized(itemsLock) {
            val own = _ownDeviceId.value
            // Before the history is read, never after: see BatchGroups.horizon.
            val horizon = batchGroups.horizon()
            val history = historyStore.all()
            val placement = batchGroups.place(history.mapTo(HashSet()) { it.deletionKey }, horizon)
            // The blocks of this session first, the rest by timestamp (.NET round-trip
            // format sorts chronologically once canonicalised) - see arrange. Then one
            // card per content, the topmost - see foldTwins.
            val entries = foldTwins(arrange(history, placement.blocks)) { contentKeys.of(it) }
            val keys = uniqueKeysFor(entries)
            val groups = tagsOfShown(entries, placement.tags)
            _items.value = entries.mapIndexed { index, entry ->
                val file = if (entry.type == ClipboardEntry.TYPE_FILE) {
                    FilePayload.parse(entry.content)?.let { fileStore.path(it.fileHash) }?.takeIf { it.exists() }
                } else {
                    null
                }
                SyncedItem(
                    entry = entry,
                    isOwn = entry.deviceId == own,
                    fileAvailable = entry.type != ClipboardEntry.TYPE_FILE || file != null,
                    file = file,
                    uniqueKey = keys[index],
                    group = groups[entry.deletionKey],
                    arrivedAtMs = placement.arrivals[entry.deletionKey] ?: 0L,
                )
            }
        }
    }

    /**
     * Rebuilds [devices] - serialised like [refreshItems] - and decides the
     * multicast lock again: everything that changes which devices are trusted
     * or connected ends up here.
     */
    fun refreshDevices() {
        synchronized(devicesLock) {
            val linked = syncManager.connectedDeviceIds()
            // Linked is not connected: a device we trust and dialled may not have accepted yet.
            val connected = syncManager.provenDeviceIds()
            val trusted = trustStore.all()
            val blockedDevices = blockStore.all()
            val ids = LinkedHashSet<String>()
            trusted.forEach { ids.add(it.publicKey) }
            // Listed even when silent: that's where it gets unblocked.
            blockedDevices.forEach { ids.add(it.deviceId) }
            beaconBook.ids().forEach(ids::add)

            _devices.value = ids.map { id ->
                val beacon = beaconBook.get(id)
                val trustedEntry = trusted.firstOrNull { it.publicKey == id }
                val blockedEntry = blockedDevices.firstOrNull { sameDeviceId(it.deviceId, id) }
                // Every address this peer is reachable at, not just one: the LAN
                // address it beaconed from, the one its last connection came
                // from, whatever it advertises for itself, and whatever we cached
                // at pairing time can all differ, and a device card that shows
                // only one of them hides why a dial is failing.
                val addresses = LinkedHashSet<String>().apply {
                    beacon?.senderIp?.takeIf { it.isNotEmpty() }?.let(::add)
                    connectionAddresses[id]?.takeIf { it.isNotEmpty() }?.let(::add)
                    beacon?.address?.takeIf { it.isNotEmpty() }?.let(::add)
                    trustedEntry?.address?.takeIf { it.isNotEmpty() }?.let(::add)
                }
                DeviceRow(
                    deviceId = id,
                    // A trusted device's stored name wins; a beacon name only
                    // fills in while there is none. A blocked one keeps the
                    // name it had when it was blocked.
                    name = peerNames.display(id, trustedEntry?.name ?: blockedEntry?.name),
                    trusted = trustedEntry != null,
                    connected = connected.contains(id),
                    addresses = addresses.toList(),
                    lastSeenAtMs = beaconBook.lastSeenAt(id),
                    online = linked.contains(id) || beaconBook.isRecent(id),
                    blocked = blockedEntry != null,
                    waiting = trustedEntry != null && linked.contains(id) && !connected.contains(id),
                    // The address the live link is using - the one the card
                    // shows. Only while there is a link: nothing is "in use"
                    // for a device that is merely nearby.
                    connectedAddress = if (connected.contains(id)) {
                        connectionAddresses[id]?.takeIf { it.isNotEmpty() }
                            ?: beacon?.senderIp?.takeIf { it.isNotEmpty() }
                    } else {
                        null
                    },
                )
            }.sortedWith(DeviceRow.STABLE_ORDER)
        }
        updateMulticastLock()
    }

    fun localAddresses(): List<String> = try {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .filter { !it.isLoopbackAddress && it.hostAddress?.contains(':') == false }
            .mapNotNull { it.hostAddress }
    } catch (e: Exception) {
        emptyList()
    }

    // ---- misc -------------------------------------------------------------

    /**
     * Holds the multicast lock only while it can help. While it's held the
     * Wi-Fi chip stops filtering broadcast and multicast frames, so the CPU
     * wakes for every mDNS, SSDP or NetBIOS packet on the LAN, not just ours -
     * and with keep-alive on (the default) that went on around the clock.
     * It's let go in the background once every trusted device has a proven
     * link: their liveness comes from heartbeats, not beacons. It comes back
     * when the app is shown, when any trusted link drops, or when a device is
     * trusted that isn't connected yet. Beacons still go out either way -
     * sending needs no lock - so peers still see and dial this phone.
     */
    private fun updateMulticastLock() = synchronized(multicastGuard) {
        if (discoveryActive && (appVisible || !everyTrustedDeviceConnected())) {
            acquireMulticastLock()
        } else {
            releaseMulticastLock()
        }
    }

    /** No trusted devices counts as not connected: a passcode beacon may still be how the first one arrives. */
    private fun everyTrustedDeviceConnected(): Boolean {
        val trusted = trustStore.all()
        if (trusted.isEmpty()) return false
        val connected = syncManager.provenDeviceIds()
        return trusted.all { it.publicKey in connected }
    }

    /** Under [multicastGuard] - see [updateMulticastLock]. */
    private fun acquireMulticastLock() {
        if (multicastLock != null) return
        runCatching {
            val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicastLock = wifi.createMulticastLock("cliplink-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    /** Under [multicastGuard]. */
    private fun releaseMulticastLock() {
        runCatching { multicastLock?.takeIf { it.isHeld }?.release() }
        multicastLock = null
    }

    fun showToast(message: String) {
        _toast.value = message
    }

    fun consumeToast() {
        _toast.value = null
    }

    private fun log(message: String) {
        Log.i(TAG, message)
        // Second precision, not minute: two events inside the same minute are
        // indistinguishable otherwise, which is useless for watching a
        // connect/disconnect flap.
        val line = LogLine(logSequence.incrementAndGet(), LocalTime.now().format(LOG_TIME_FORMAT), message)
        _log.update { existing -> (listOf(line) + existing).take(MAX_LOG_LINES) }
    }

    private companion object {
        const val TAG = "ClipLinkNet"
        const val MAX_LOG_LINES = 60
        const val RECONNECT_INTERVAL_MS = 30_000L
        const val HOUSEKEEPING_INTERVAL_MS = 5_000L

        /** How long a pairing request waits for an answer: the same as its notification. */
        const val PAIRING_REQUEST_TTL_MS = 3 * 60 * 1000L
        const val CONNECT_TIMEOUT_MS = 3_000
        const val READY_TIMEOUT_MS = 15_000L

        const val IDENTITY_RETRY_MIN_MS = 2_000L
        const val IDENTITY_RETRY_MAX_MS = 30_000L
        const val BIND_RETRY_MIN_MS = 1_000L
        const val BIND_RETRY_MAX_MS = 30_000L
        const val ACCEPT_ERROR_PAUSE_MS = 250L
        const val ACCEPT_ERROR_PAUSE_MAX_MS = 2_000L
        const val MAX_ACCEPT_FAILURES = 20
        const val DROP_LOG_INTERVAL_MS = 30_000L

        const val FAULT_LISTENER = "listener"
        const val FAULT_IDENTITY = "identity"

        val LOG_TIME_FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm:ss")
    }
}
