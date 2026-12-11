package io.uaena.cliplink.store

import android.content.Context
import android.os.Build
import android.provider.Settings
import java.util.Locale

/**
 * Small local preferences that aren't identity or trust.
 *
 * The Tailscale IP is typed in by hand for the same reason as on HarmonyOS:
 * the Windows daemon shells out to `tailscale ip -4` to learn its own tailnet
 * address, and a sandboxed mobile app has no equivalent - there is no API to
 * ask another installed app for its state, and Tailscale exposes none. Once
 * entered it's used exactly the way Windows uses its auto-detected one: in
 * the LAN beacon, so a trusted peer can cache it for later off-LAN
 * reconnects, and in the pairing payload.
 */
class DeviceSettings(context: Context) {

    private val appContext = context.applicationContext
    private val prefs = appContext
        .getSharedPreferences("cliplink_device_settings", Context.MODE_PRIVATE)

    /**
     * The name typed on the Me screen. Empty means "use [systemDeviceName]" -
     * kept that way rather than resolved and stored, so renaming the phone
     * itself later still shows through to peers.
     */
    var deviceNameOverride: String
        get() = prefs.getString(DEVICE_NAME_KEY, "") ?: ""
        set(value) {
            prefs.edit().putString(DEVICE_NAME_KEY, value.trim()).commit()
        }

    /**
     * What the phone calls itself, with no permission needed: the name set
     * under About phone where the platform exposes it, else manufacturer and
     * model. The System "device_name" key is an OEM one, not SDK, and from S
     * on the settings provider can refuse reads of non-SDK keys with a
     * SecurityException - hence runCatching around both reads, not just the
     * unusual one.
     */
    fun systemDeviceName(): String {
        val resolver = appContext.contentResolver
        runCatching { Settings.Global.getString(resolver, Settings.Global.DEVICE_NAME) }
            .getOrNull()?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        runCatching { Settings.System.getString(resolver, "device_name") }
            .getOrNull()?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }

        val manufacturer = Build.MANUFACTURER.orEmpty().trim()
        val model = Build.MODEL.orEmpty().trim()
        return when {
            manufacturer.isEmpty() -> model
            // "Pixel 8" needs "Google" in front; "SM-S918B" needs "Samsung";
            // "OnePlus 9" already says who made it.
            model.startsWith(manufacturer, ignoreCase = true) -> model
            else -> "${manufacturer.replaceFirstChar { it.titlecase(Locale.ROOT) }} $model"
        }.ifEmpty { "Android" }
    }

    var tailscaleIp: String
        get() = prefs.getString(TAILSCALE_IP_KEY, "") ?: ""
        set(value) {
            prefs.edit().putString(TAILSCALE_IP_KEY, value.trim()).commit()
        }

    // The four switches below use apply(), not commit(), like syncedLayout:
    // they're flipped from the Me screen on the main thread, and apply()
    // updates the in-memory value at once (so ClipLinkService.start right after
    // already sees it) while the XML write happens off the UI thread. The
    // notification's Stop writes keepAlive from a service, and the system
    // finishes pending apply() writes when a service stops.

    /** Whether the foreground service should keep sync alive with the app closed. */
    var keepAlive: Boolean
        get() = prefs.getBoolean(KEEP_ALIVE_KEY, true)
        set(value) {
            prefs.edit().putBoolean(KEEP_ALIVE_KEY, value).apply()
        }

    /** Auto-copy a received item straight to the system clipboard. */
    var autoApply: Boolean
        get() = prefs.getBoolean(AUTO_APPLY_KEY, true)
        set(value) {
            prefs.edit().putBoolean(AUTO_APPLY_KEY, value).apply()
        }

    /**
     * Sync whatever is on the clipboard the moment the app is opened.
     *
     * This is the closest Android allows to the Windows daemon's silent
     * background capture: reading the clipboard requires foreground focus
     * since Android 10, so "when the app comes forward" is the only automatic
     * moment available. Echo suppression (see ClipboardBridge.lastWrite)
     * keeps it from re-sending something that just arrived.
     */
    var autoCapture: Boolean
        get() = prefs.getBoolean(AUTO_CAPTURE_KEY, true)
        set(value) {
            prefs.edit().putBoolean(AUTO_CAPTURE_KEY, value).apply()
        }

    /** Whether [autoCapture] was ever set, by the Me switch or the first-launch sheet, rather than read as its default. */
    val autoCaptureChosen: Boolean
        get() = prefs.contains(AUTO_CAPTURE_KEY)

    /**
     * The privacy policy was agreed to in the first-launch sheet (see
     * ui/onboarding). Until it is, the app reads no clipboard, asks for no
     * permission and starts no networking. commit(), not apply(): the answer
     * must outlive a process killed straight after the tap.
     */
    var privacyAgreed: Boolean
        get() = prefs.getBoolean(PRIVACY_AGREED_KEY, false)
        set(value) {
            prefs.edit().putBoolean(PRIVACY_AGREED_KEY, value).commit()
        }

    /**
     * The Synced tab's layout, "grid" (the default) or "list": kept so the tab
     * opens the way it was left. A string, so this class needn't know the UI's
     * enum; anything unknown reads as the default.
     */
    var syncedLayout: String
        get() = if (prefs.getString(SYNCED_LAYOUT_KEY, "grid") == "list") "list" else "grid"
        set(value) {
            // apply(), not commit(): a tap on the toggle shouldn't wait for the disk.
            prefs.edit().putString(SYNCED_LAYOUT_KEY, value).apply()
        }

    /** Take the color scheme from the wallpaper instead of ClipLink's own palette. */
    var dynamicColor: Boolean
        get() = prefs.getBoolean(DYNAMIC_COLOR_KEY, true)
        set(value) {
            prefs.edit().putBoolean(DYNAMIC_COLOR_KEY, value).apply()
        }

    /**
     * The Auto connect switch, or null when nothing was ever stored (a build
     * from before the switch): see [io.uaena.cliplink.engine.AutoConnect.resolve]
     * for what that reads as. commit(), not apply(): the engine reads it back
     * on another thread right after it is written.
     */
    var autoConnect: Boolean?
        get() = if (prefs.contains(AUTO_CONNECT_KEY)) prefs.getBoolean(AUTO_CONNECT_KEY, false) else null
        set(value) {
            val edit = prefs.edit()
            if (value == null) edit.remove(AUTO_CONNECT_KEY) else edit.putBoolean(AUTO_CONNECT_KEY, value)
            edit.commit()
        }

    /**
     * The Discoverability setting as stored: "on", "when_pairing" or "off"
     * (see [io.uaena.cliplink.engine.Discoverability]), null when never set.
     * commit(), as for [autoConnect]: the engine's network threads read the
     * value it keeps right after this is written.
     */
    var discoverability: String?
        get() = prefs.getString(DISCOVERABILITY_KEY, null)
        set(value) {
            prefs.edit().putString(DISCOVERABILITY_KEY, value).commit()
        }

    private companion object {
        const val AUTO_CONNECT_KEY = "auto_connect"
        const val DISCOVERABILITY_KEY = "discoverability"
        const val DEVICE_NAME_KEY = "device_name"
        const val TAILSCALE_IP_KEY = "tailscale_ip"
        const val KEEP_ALIVE_KEY = "keep_alive"
        const val AUTO_APPLY_KEY = "auto_apply"
        const val AUTO_CAPTURE_KEY = "auto_capture"
        const val DYNAMIC_COLOR_KEY = "dynamic_color"
        const val SYNCED_LAYOUT_KEY = "synced_layout"
        const val PRIVACY_AGREED_KEY = "privacy_agreed"
    }
}
