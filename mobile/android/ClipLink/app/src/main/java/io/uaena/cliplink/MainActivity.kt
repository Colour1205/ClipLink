package io.uaena.cliplink

import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.lifecycle.lifecycleScope
import io.uaena.cliplink.clipboard.ClipboardBridge
import io.uaena.cliplink.engine.ClipLinkEngine
import io.uaena.cliplink.engine.SyncedItem
import io.uaena.cliplink.net.PairingLink
import io.uaena.cliplink.service.ClipLinkService
import io.uaena.cliplink.ui.AppActions
import io.uaena.cliplink.ui.AppState
import io.uaena.cliplink.ui.AutoConnectActions
import io.uaena.cliplink.ui.ClipLinkApp
import io.uaena.cliplink.ui.LocalOwnCopy
import io.uaena.cliplink.ui.MeActions
import io.uaena.cliplink.ui.PairViewModel
import io.uaena.cliplink.ui.PairingScreenChange
import io.uaena.cliplink.ui.SyncedActions
import io.uaena.cliplink.ui.SyncedLayout
import io.uaena.cliplink.ui.showPageUnderNavigationBar
import io.uaena.cliplink.ui.rememberLocalAddresses
import io.uaena.cliplink.ui.onboarding.OnboardingActions
import io.uaena.cliplink.ui.onboarding.OnboardingFlow
import io.uaena.cliplink.ui.onboarding.OnboardingSheet
import io.uaena.cliplink.ui.onboarding.OnboardingStep
import io.uaena.cliplink.ui.onboarding.PRIVACY_URL
import io.uaena.cliplink.ui.theme.ClipLinkTheme
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {

    private val engine: ClipLinkEngine by lazy { ClipLinkApplication.engine() }

    /** What the Pair screen's Connect is doing - in a ViewModel so a rotation neither cancels nor loses it. */
    private val pairModel: PairViewModel by viewModels()

    /**
     * A pairing link ClipLink was opened with - a scanner read another
     * device's pairing QR code (see PairingLink) - until the UI has taken it up.
     */
    private var pendingPairLink by mutableStateOf<String?>(null)

    /**
     * The Me screen's keep-alive switch. Read again on every resume: the
     * notification's Stop turns the setting off while this screen is away,
     * and a switch seeded once went on saying "on".
     */
    private var keepAliveSetting by mutableStateOf(false)

    /**
     * The Me screen's Send clipboard on open switch. Here, not in the
     * composition, because the first-launch sheet sets it as well (its
     * clipboard Allow is that switch, and Agree may turn it off).
     */
    private var autoCaptureSetting by mutableStateOf(false)

    /**
     * The first-launch sheet (ui/onboarding) is up: from the first launch
     * until Start. Kept over a recreation, since after Agree it can no longer
     * be told from the stored consent alone.
     */
    private var onboardingOpen by mutableStateOf(false)

    /** Whether the UI has the pairing screen up - [onStart] and [onStop] tell the engine whether it is showing. */
    private var pairScreenOpen = false

    /** Set by onResume: the on-open capture runs once the window has focus (see [ClipLinkEngine.captureOnOpen]). */
    private var captureOnFocus = false

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        // Nothing to say here: a denied ACCESS_LOCAL_NETWORK shows on the
        // Synced screen's status pill, which also opens the settings.
    }

    private val pickFileLauncher = registerForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri ->
        // The same path as the share sheet (see ShareReceiverActivity): a
        // picked photo is synced as the file it is, streamed, size-capped.
        uri?.let { engine.shareIn(null, listOf(it)) { outcome -> if (outcome.needsAttentionInApp) engine.showToast(outcome.message) } }
    }

    /**
     * The file a Save from a card's menu copies, while the system asks where
     * to put it. Kept over a recreation (a rotation while the picker is open),
     * or the place picked would be left an empty file.
     */
    private var pendingSave: File? = null

    private val saveFileLauncher = registerForActivityResult(
        // The kind of file the name says, not "anything": a picker then offers
        // the right folders and keeps the name as it is.
        object : ActivityResultContracts.CreateDocument("*/*") {
            override fun createIntent(context: Context, input: String): Intent =
                super.createIntent(context, input).setType(ClipboardBridge.guessMimeType(input))
        },
    ) { uri ->
        val source = pendingSave
        pendingSave = null
        if (uri == null || source == null) return@registerForActivityResult
        lifecycleScope.launch {
            val saved = withContext(Dispatchers.IO) {
                try {
                    contentResolver.openOutputStream(uri)?.use { out -> source.inputStream().use { it.copyTo(out) } } != null
                } catch (e: Exception) {
                    false
                }
            }
            engine.showToast(if (saved) "Saved." else "Couldn't save that file.")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        window.showPageUnderNavigationBar()
        super.onCreate(savedInstanceState)
        pendingSave = savedInstanceState?.getString(KEY_PENDING_SAVE)?.let(::File)

        val agreed = engine.deviceSettings.privacyAgreed
        onboardingOpen = savedInstanceState?.getBoolean(KEY_ONBOARDING_OPEN) ?: OnboardingFlow.shouldShow(agreed)
        // Nothing reads the clipboard, asks for a permission or touches the
        // network before the privacy policy is agreed to: a first launch
        // starts from the sheet's Agree instead (see agreeToPrivacy).
        if (agreed) startServices()
        // Only for a fresh launch. A recreation (rotation, dark mode, language)
        // has already asked; asking again re-fired the callback at once for a
        // permission that is permanently denied, and so its "off" notice, on
        // every rotation.
        if (savedInstanceState == null) {
            // Not for a recreation: the intent is still this one, and it was taken.
            pendingPairLink = pairLinkIn(intent)
            // The first launch asks on the sheet's permissions step instead,
            // one Allow at a time, not in a stack of prompts over the sheet.
            if (agreed) requestPermissions()
            // The human-named copies made for sharing are never needed for
            // long, and each doubles a blob's storage: clear out the stale ones.
            lifecycleScope.launch(Dispatchers.IO) { engine.clipboard.pruneSharedCopies() }
        }
        keepAliveSetting = engine.deviceSettings.keepAlive
        autoCaptureSetting = engine.deviceSettings.autoCapture

        val ownCopy: (String) -> Unit = engine::copyOwnText
        setContent {
            val dynamicColor = remember { mutableStateOf(engine.deviceSettings.dynamicColor) }

            ClipLinkTheme(dynamicColor = dynamicColor.value) {
                val items by engine.items.collectAsState()
                val devices by engine.devices.collectAsState()
                val connectedCount by engine.connectedCount.collectAsState()
                val discovering by engine.discoveryRunning.collectAsState()
                val ownDeviceId by engine.ownDeviceId.collectAsState()
                val pairingRequest by engine.pairingRequest.collectAsState()
                val hasPassphrase by engine.hasPassphrase.collectAsState()
                val passphraseBusy by engine.passphraseBusy.collectAsState()
                val tailscaleIp by engine.tailscaleIp.collectAsState()
                val deviceNameOverride by engine.deviceNameOverride.collectAsState()
                val defaultDeviceName by engine.defaultDeviceName.collectAsState()
                val toast by engine.toast.collectAsState()
                val autoConnect by engine.autoConnect.collectAsState()
                val discoverability by engine.discoverability.collectAsState()
                // Follows the network (see rememberLocalAddresses): read once
                // per device id, it showed the last network's addresses for good.
                val localAddresses = rememberLocalAddresses(engine::localAddresses)

                var autoApply by remember { mutableStateOf(engine.deviceSettings.autoApply) }
                val pairStatus by pairModel.status.collectAsState()

                // What is copied out of an item or a device screen is ClipLink's own clip (see OwnSelectionContainer).
                CompositionLocalProvider(LocalOwnCopy provides ownCopy) {
                    ClipLinkApp(
                        state = AppState(
                            items = items,
                            devices = devices,
                            connectedCount = connectedCount,
                            discovering = discovering,
                            ownDeviceId = ownDeviceId,
                            deviceNameOverride = deviceNameOverride,
                            defaultDeviceName = defaultDeviceName,
                            // Recomputed on every recomposition, and the two name
                            // flows collected above are what recompose it after a
                            // rename - so the QR code never shows a stale name.
                            pairingPayload = engine.pairingPayload(),
                            pairingRequest = pairingRequest,
                            hasPassphrase = hasPassphrase,
                            passphraseBusy = passphraseBusy,
                            tailscaleIp = tailscaleIp,
                            keepAlive = keepAliveSetting,
                            autoApply = autoApply,
                            autoCapture = autoCaptureSetting,
                            dynamicColor = dynamicColor.value,
                            localAddresses = localAddresses,
                            autoConnect = autoConnect,
                            discoverability = discoverability,
                            toast = toast,
                        ),
                        pairStatus = pairStatus,
                        pairLink = pendingPairLink,
                        onPairLinkTaken = { pendingPairLink = null },
                        initialSyncedLayout = if (engine.deviceSettings.syncedLayout == "list") SyncedLayout.List else SyncedLayout.Grid,
                        onSyncedLayoutChange = { engine.deviceSettings.syncedLayout = if (it == SyncedLayout.List) "list" else "grid" },
                        actions = AppActions(
                            synced = SyncedActions(
                                onCopy = ::copyItem,
                                onShare = ::shareItem,
                                onDelete = engine::deleteItem,
                                onSyncClipboard = engine::captureAndBroadcast,
                                onPickFile = { pickFileLauncher.launch(arrayOf("*/*")) },
                                onExpandGroup = engine::expandGroup,
                                onCollapseGroup = engine::collapseGroup,
                                onOpenFile = ::openFile,
                                onSaveFile = ::saveFile,
                                dragClipFor = ::dragClipFor,
                            ),
                            autoConnect = AutoConnectActions(
                                onAutoConnectChange = engine::setAutoConnect,
                                onSetPassphrase = { passphrase ->
                                    // The first passcode turns Auto connect on (it is
                                    // what it is for); a changed one leaves the switch.
                                    val first = !engine.hasPassphrase.value
                                    lifecycleScope.launch {
                                        if (engine.setPassphrase(passphrase) && first) engine.setAutoConnect(true)
                                    }
                                },
                                onClearPassphrase = engine::clearPassphrase,
                            ),
                            me = MeActions(
                                onSaveTailscaleIp = engine::saveTailscaleIp,
                                onSaveDeviceName = engine::saveDeviceName,
                                onKeepAliveChange = { enabled ->
                                    keepAliveSetting = enabled
                                    engine.deviceSettings.keepAlive = enabled
                                    if (enabled) ClipLinkService.start(this@MainActivity) else ClipLinkService.stop(this@MainActivity)
                                },
                                onAutoApplyChange = { enabled ->
                                    autoApply = enabled
                                    engine.deviceSettings.autoApply = enabled
                                },
                                onAutoCaptureChange = ::setAutoCapture,
                                onDynamicColorChange = { enabled ->
                                    dynamicColor.value = enabled
                                    engine.deviceSettings.dynamicColor = enabled
                                },
                                onClearHistory = engine::clearHistory,
                            ),
                            onDiscoverabilityChange = engine::setDiscoverability,
                            onTrust = { engine.trustDevice(it.deviceId) },
                            onUntrust = { engine.untrustDevice(it.deviceId) },
                            onBlock = { engine.blockDevice(it.deviceId) },
                            onUnblock = { engine.unblockDevice(it.deviceId) },
                            onPairingScreenChange = { change ->
                                pairScreenOpen = change.showing
                                engine.setPairingScreenShowing(change.showing)
                                // Opening it ends any quiet time; leaving it forgets what the last
                                // attempt answered. A restored screen (a rotation) does neither:
                                // it is the same visit, and the quiet times it kept still stand.
                                when (change) {
                                    PairingScreenChange.Opened -> engine.clearRequestQuiet()
                                    PairingScreenChange.Closed -> pairModel.clear()
                                    PairingScreenChange.Restored -> Unit
                                }
                            },
                            onPair = { raw -> pairModel.pair(raw, engine::pairWith) },
                            onAcceptPairing = { engine.acceptPairing() },
                            onRejectPairing = { engine.rejectPairing() },
                            onToastShown = engine::consumeToast,
                        ),
                    )
                    // Over the app: the composition's root stacks its children.
                    Onboarding()
                }
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        pendingSave?.let { outState.putString(KEY_PENDING_SAVE, it.path) }
        outState.putBoolean(KEY_ONBOARDING_OPEN, onboardingOpen)
    }

    /** The first-launch sheet, over the app. Its step is kept over a rotation. */
    @Composable
    private fun Onboarding() {
        var step by rememberSaveable { mutableStateOf(OnboardingStep.Welcome) }
        OnboardingSheet(
            visible = onboardingOpen,
            step = step,
            onStepChange = { step = it },
            clipboardAllowed = autoCaptureSetting,
            actions = OnboardingActions(
                onPolicy = { openInBrowser(PRIVACY_URL) },
                onAgree = {
                    agreeToPrivacy()
                    step = OnboardingStep.Permissions
                },
                // ClipLink can't work without it, so it closes - as on HarmonyOS.
                onDisagree = ::finishAndRemoveTask,
                onAllowClipboard = {
                    setAutoCapture(true)
                    // The window has focus (the tap was on it), so the clipboard can be read now.
                    engine.captureOnOpen()
                },
                onStart = { onboardingOpen = false },
            ),
        )
    }

    /**
     * Agree: the answer is kept, and the app starts for real. Send clipboard
     * on open starts off unless it was chosen before (see
     * [OnboardingFlow.autoCaptureAfterAgree]); the permissions step can turn
     * it on.
     */
    private fun agreeToPrivacy() {
        val settings = engine.deviceSettings
        settings.privacyAgreed = true
        setAutoCapture(OnboardingFlow.autoCaptureAfterAgree(settings.autoCaptureChosen, settings.autoCapture))
        startServices()
        // onResume ran before Agree, when the engine wasn't started: this is its foregrounding.
        engine.onForeground(capture = false)
    }

    /** The engine, and the keep-alive service when it is on. Only once the privacy policy is agreed to. */
    private fun startServices() {
        engine.start()
        if (engine.deviceSettings.keepAlive) ClipLinkService.start(this)
    }

    private fun setAutoCapture(enabled: Boolean) {
        autoCaptureSetting = enabled
        engine.deviceSettings.autoCapture = enabled
    }

    /** A page in the browser; with no browser to open it, nothing happens. */
    private fun openInBrowser(url: String) {
        runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
    }

    /** A pairing link that arrives while ClipLink is already running (launchMode singleTask). */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pairLinkIn(intent)?.let { pendingPairLink = it }
    }

    /** The pairing link an intent carries, if it is one of ClipLink's. */
    private fun pairLinkIn(intent: Intent?): String? =
        intent?.takeIf { it.action == Intent.ACTION_VIEW }?.dataString?.takeIf { PairingLink.isLink(it) }

    override fun onStart() {
        super.onStart()
        // Back from the background with the pairing screen still up: When
        // pairing makes this device visible again (see onStop).
        if (pairScreenOpen) engine.setPairingScreenShowing(true)
    }

    override fun onStop() {
        super.onStop()
        // The pairing screen's open and closed follow in-app navigation only.
        // Left showing here, a phone with keep-alive on went on taking
        // strangers' requests after the user went Home from that screen. Not
        // for a recreation (a rotation, a theme switch): it is the same screen
        // a moment later, and hiding would drop a request somebody is looking at.
        if (!isChangingConfigurations) engine.setPairingScreenShowing(false)
    }

    override fun onResume() {
        super.onResume()
        keepAliveSetting = engine.deviceSettings.keepAlive
        // Foregrounding is the other moment besides a cold start that deserves
        // an immediate reconnect: a backgrounded app's UDP socket can be torn
        // down by the OS without any error surfacing.
        engine.onForeground(capture = false)
        // The capture waits for the window's focus, which comes after this:
        // Android 10+ refuses a clipboard read before it, without a word.
        captureOnFocus = true
        if (hasWindowFocus()) captureOnceFocused()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && captureOnFocus) captureOnceFocused()
    }

    override fun onPause() {
        super.onPause()
        captureOnFocus = false
    }

    /**
     * Once per resume, not on every focus change: focus also comes back when
     * the notification shade or a dialog closes, and each read of the
     * clipboard shows the system's "pasted from your clipboard" notice.
     */
    private fun captureOnceFocused() {
        captureOnFocus = false
        engine.captureOnOpen()
    }

    @SuppressLint("InlinedApi")
    private fun requestPermissions() {
        val wanted = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 37) {
            wanted += Manifest.permission.ACCESS_LOCAL_NETWORK
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            wanted += Manifest.permission.POST_NOTIFICATIONS
        }
        // Only what isn't granted yet: asking for a granted one is a pointless
        // round trip, and every launch asked.
        wanted.removeAll { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        if (wanted.isNotEmpty()) {
            permissionLauncher.launch(wanted.toTypedArray())
        }
    }

    /**
     * Copy, off the main thread: for a file or an image, putting it on the
     * clipboard copies or decodes it (up to a gigabyte), which on the main
     * thread was an ANR - and any failure is the toast, never a crash.
     */
    private fun copyItem(item: SyncedItem) {
        lifecycleScope.launch {
            val copied = withContext(Dispatchers.IO) {
                try {
                    engine.applyToClipboard(item)
                } catch (e: Exception) {
                    false
                } catch (e: OutOfMemoryError) {
                    false
                }
            }
            if (!copied) engine.showToast("Couldn't copy that item.")
        }
    }

    private var shareJob: Job? = null

    /**
     * Share, with everything heavy off the main thread (see
     * [ClipboardBridge.prepareShare], which also never throws): a gigabyte
     * file used to be copied right here, a full disk or an evicted blob
     * crashed the app, and a long text blew the Binder limit.
     */
    private fun shareItem(item: SyncedItem) {
        if (shareJob?.isActive == true) return // a double tap: one sheet is enough
        shareJob = lifecycleScope.launch {
            val payload = withContext(Dispatchers.IO) { engine.clipboard.prepareShare(item.entry) }

            val send = Intent(Intent.ACTION_SEND).apply { addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            when (payload) {
                is ClipboardBridge.SharePayload.Unavailable -> {
                    engine.showToast(payload.message)
                    return@launch
                }

                is ClipboardBridge.SharePayload.Text -> {
                    send.type = "text/plain"
                    send.putExtra(Intent.EXTRA_TEXT, payload.text)
                }

                is ClipboardBridge.SharePayload.Stream -> {
                    send.type = payload.mimeType
                    send.putExtra(Intent.EXTRA_STREAM, payload.uri)
                }
            }
            // ClipLink is a share target itself; offering it here would only
            // sync the item straight back as a new one.
            val chooser = Intent.createChooser(send, "Share").putExtra(
                Intent.EXTRA_EXCLUDE_COMPONENTS,
                arrayOf(ComponentName(this@MainActivity, ShareReceiverActivity::class.java)),
            )
            try {
                startActivity(chooser)
            } catch (e: Exception) {
                // No share sheet, or an intent the system refused to carry.
                engine.showToast("Couldn't open the share sheet.")
            }
        }
    }

    private var openJob: Job? = null

    /** Opens a file in the app the system picks for it (a card's menu: Open). */
    private fun openFile(item: SyncedItem) {
        if (openJob?.isActive == true) return
        openJob = lifecycleScope.launch {
            // The same human-named copy a share hands out, made off the main thread.
            val payload = withContext(Dispatchers.IO) { engine.clipboard.prepareShare(item.entry) }
            if (payload !is ClipboardBridge.SharePayload.Stream) {
                engine.showToast((payload as? ClipboardBridge.SharePayload.Unavailable)?.message ?: "Couldn't open that file.")
                return@launch
            }
            val view = Intent(Intent.ACTION_VIEW)
                .setDataAndType(payload.uri, payload.mimeType)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            try {
                startActivity(view)
            } catch (e: ActivityNotFoundException) {
                engine.showToast("No app here can open that file.")
            } catch (e: Exception) {
                engine.showToast("Couldn't open that file.")
            }
        }
    }

    /** Asks where to save a file, and copies it there (a card's menu: Save). */
    private fun saveFile(item: SyncedItem) {
        val source = item.file
        if (source == null) {
            engine.showToast("That file hasn't finished transferring yet.")
            return
        }
        pendingSave = source
        try {
            saveFileLauncher.launch(item.filePayload?.fileName ?: "File")
        } catch (e: ActivityNotFoundException) {
            pendingSave = null
            engine.showToast("No app here can save files.")
        }
    }

    /**
     * What a card dragged out of ClipLink carries into the app it is dropped
     * in: the text, or the picture or file as a content:// URI (the same
     * human-named copy a share hands out). Null while there is nothing to
     * give (a file still arriving): the drag then carries nothing. BLOCKING -
     * a file is copied - so for the IO dispatcher.
     */
    private fun dragClipFor(item: SyncedItem): ClipData? =
        when (val payload = engine.clipboard.prepareShare(item.entry)) {
            is ClipboardBridge.SharePayload.Text -> ClipData.newPlainText(ClipboardBridge.CLIP_LABEL, payload.text)
            is ClipboardBridge.SharePayload.Stream -> ClipData(
                ClipDescription(ClipboardBridge.CLIP_LABEL, arrayOf(payload.mimeType)),
                ClipData.Item(payload.uri),
            )
            is ClipboardBridge.SharePayload.Unavailable -> null
        }

    private companion object {
        /** [pendingSave] over a recreation. */
        const val KEY_PENDING_SAVE = "pending_save"

        /** [onboardingOpen] over a recreation. */
        const val KEY_ONBOARDING_OPEN = "onboarding_open"
    }
}
