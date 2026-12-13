// HarmonyOS apps are sandboxed and have no equivalent of Windows's
// TailscaleHelper.cs (which shells out to `tailscale ip -4` to learn this
// device's own tailnet address) - there's no API to ask another installed
// app for its state, and Tailscale doesn't expose one. This is the
// phone-side substitute: the user copies their tailnet IP from the
// Tailscale app once and pastes it in here, and it's used exactly the way
// Windows uses its auto-detected one - carried in the LAN beacon (so a
// trusted peer can cache it for later off-LAN reconnects, see SyncManager's
// off-LAN reconnect loop and Discovery.ets's ownAddress) and in the QR/
// manual pairing payload (see Index.ets's refreshPairingPayload).

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import fs from '@ohos.file.fs';
import { autoConnectAtFirstRun } from './AutoConnect';
import { DEFAULT_DISCOVERABILITY, Discoverability, parseDiscoverability } from './Discoverability';
import { InstallTraces, notifyReceivedAtFirstRun } from './InstallAge';
import { PREFERENCES_NAME as TRUST_STORE_NAME } from './TrustStore';
import { HISTORY_FILE } from '../storage/HistoryAccess';

const PREFERENCES_NAME = 'cliplink_device_settings';
const TAILSCALE_IP_KEY = 'tailscale_ip';
// auto_apply shares its key name with the Android app's DeviceSettings.kt.
// auto_capture_on_open is Android's autoCapture: on HarmonyOS it reads the
// clipboard in the foreground through the ACL-granted READ_PASTEBOARD, with
// the new-copy hint for whoever refuses it. HarmonyOS has no wallpaper
// colours, so a colour theme picker stands in for dynamicColor. Android's
// keepAlive has no working equivalent (see Index.ets's Sync section).
const AUTO_APPLY_KEY = 'auto_apply';
const NOTICE_NEW_COPIES_KEY = 'notice_new_copies';
const NOTIFY_RECEIVED_KEY = 'notify_received_items';
const AUTO_CAPTURE_KEY = 'auto_capture_on_open';
const PASTEBOARD_ASKED_KEY = 'pasteboard_permission_asked';
const ACCENT_THEME_KEY = 'accent_theme';
const LAST_SEEN_CLIP_COUNT_KEY = 'last_seen_clip_count';
// ClipboardWatcher's LastWrite (storage/ContentPrint.ets), as JSON
// {"prints":[...],"count":n}. New in this build; older ones kept nothing.
const LAST_WRITE_KEY = 'lastWrite';
const BOTTOM_GLOW_KEY = 'bottom_glow';
const CARD_TRANSPARENCY_KEY = 'card_transparency';
const SYNCED_VIEW_MODE_KEY = 'synced_view_mode';
// The Card transparency slider's default (percent), the same on every platform that has the slider.
const DEFAULT_CARD_TRANSPARENCY = 35;
// The user's own name for this device (see DeviceName.ets); '' means use
// the system's.
const DEVICE_NAME_KEY = 'device_name';
// Auto connect (the passcode's auto-trust) on or off; see AutoConnect.ets.
// Absent until the first run of the build that added it.
const AUTO_CONNECT_KEY = 'auto_connect';
// Discoverability, 'on' | 'pairing' | 'off' (see Discoverability.ets).
// Absent until the first run of the build that added it.
const DISCOVERABILITY_KEY = 'discoverability';
// The privacy policy was agreed to in the first-launch sheet (see
// onboarding/OnboardingSheet.ets). Until it is, the app reads no clipboard,
// asks for no permission and starts no networking.
const PRIVACY_AGREED_KEY = 'privacy_agreed';
// The Bluetooth LE fallback (ble/BleController.ets). On by default: it runs
// once ACCESS_BLUETOOTH is granted too (see ble/BleGate.ets).
const BLE_FALLBACK_KEY = 'ble_fallback';

function fileThere(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (e) {
    return false;
  }
}

export class DeviceSettings {
  private async getPrefs(context: common.UIAbilityContext): Promise<preferences.Preferences> {
    return preferences.getPreferences(context, PREFERENCES_NAME);
  }

  private async getBool(context: common.UIAbilityContext, key: string, fallback: boolean): Promise<boolean> {
    const prefs = await this.getPrefs(context);
    return prefs.getSync(key, fallback) as boolean;
  }

  private async setBool(context: common.UIAbilityContext, key: string, value: boolean): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(key, value);
    await prefs.flush();
  }

  // Put a received item straight onto this device's clipboard. Off, items
  // still arrive and are listed - they just wait for Copy/Share/Save.
  getAutoApply(context: common.UIAbilityContext): Promise<boolean> {
    return this.getBool(context, AUTO_APPLY_KEY, true);
  }

  setAutoApply(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, AUTO_APPLY_KEY, value);
  }

  // Highlight the Paste button when something new was copied (including
  // while ClipLink was in the background).
  getNoticeNewCopies(context: common.UIAbilityContext): Promise<boolean> {
    return this.getBool(context, NOTICE_NEW_COPIES_KEY, true);
  }

  setNoticeNewCopies(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, NOTICE_NEW_COPIES_KEY, value);
  }

  // "Send my clipboard when I open ClipLink": needs READ_PASTEBOARD (see
  // clipboard/PasteboardPermission.ets), and on by default like Android's.
  getAutoCapture(context: common.UIAbilityContext): Promise<boolean> {
    return this.getBool(context, AUTO_CAPTURE_KEY, true);
  }

  setAutoCapture(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, AUTO_CAPTURE_KEY, value);
  }

  // Whether the clipboard-access prompt has been shown once on its own, at
  // first run - so a refusal is not asked again at every start.
  getPasteboardAsked(context: common.UIAbilityContext): Promise<boolean> {
    return this.getBool(context, PASTEBOARD_ASKED_KEY, false);
  }

  setPasteboardAsked(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, PASTEBOARD_ASKED_KEY, value);
  }

  getPrivacyAgreedSync(context: common.UIAbilityContext): boolean {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(PRIVACY_AGREED_KEY, false) as boolean;
  }

  setPrivacyAgreed(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, PRIVACY_AGREED_KEY, value);
  }

  // A notification for an item that arrives while ClipLink is out of view.
  // Off on a fresh install, kept on after an upgrade (see settleNotifyReceivedSync).
  async getNotifyReceived(context: common.UIAbilityContext): Promise<boolean> {
    return this.settleNotifyReceivedSync(context);
  }

  // Stores the switch's starting value the first time a build that has the
  // off default runs, so it never changes behind the user's back. Called
  // first thing at start, before anything of this run is stored: that is
  // what tells a fresh install from an upgrade (see InstallAge.ets).
  settleNotifyReceivedSync(context: common.UIAbilityContext): boolean {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    if (prefs.hasSync(NOTIFY_RECEIVED_KEY)) return prefs.getSync(NOTIFY_RECEIVED_KEY, false) as boolean;
    const traces: InstallTraces = {
      settingsKeys: Object.keys(prefs.getAllSync()),
      hasHistory: fileThere(`${context.filesDir}/${HISTORY_FILE}`),
      hasTrustStore: fileThere(`${context.preferencesDir}/${TRUST_STORE_NAME}`),
    };
    const initial: boolean = notifyReceivedAtFirstRun(traces);
    prefs.putSync(NOTIFY_RECEIVED_KEY, initial);
    void prefs.flush();
    return initial;
  }

  setNotifyReceived(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, NOTIFY_RECEIVED_KEY, value);
  }

  // Key of the chosen colour theme (see Index.ets's THEMES); '' means the
  // default. Synchronous so the page can read it in aboutToAppear, before
  // its first frame, instead of flashing the default colour and switching.
  getAccentThemeSync(context: common.UIAbilityContext): string {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(ACCENT_THEME_KEY, '') as string;
  }

  async setAccentTheme(context: common.UIAbilityContext, key: string): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(ACCENT_THEME_KEY, key);
    await prefs.flush();
  }

  // Appearance settings, read synchronously for the same no-flash reason
  // as getAccentThemeSync.
  getBottomGlowSync(context: common.UIAbilityContext): boolean {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(BOTTOM_GLOW_KEY, true) as boolean;
  }

  setBottomGlow(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, BOTTOM_GLOW_KEY, value);
  }

  // Percent, 0 = opaque cards (the default).
  getCardTransparencySync(context: common.UIAbilityContext): number {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(CARD_TRANSPARENCY_KEY, DEFAULT_CARD_TRANSPARENCY) as number;
  }

  async setCardTransparency(context: common.UIAbilityContext, percent: number): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(CARD_TRANSPARENCY_KEY, percent);
    await prefs.flush();
  }

  // The Synced tab's layout, 'waterfall' (the grid, the default) or 'list'.
  // Synchronous for the same reason as getAccentThemeSync: the tab should
  // open the way it was left, not flip to it after its first frame.
  getSyncedViewModeSync(context: common.UIAbilityContext): string {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    const mode: string = prefs.getSync(SYNCED_VIEW_MODE_KEY, 'waterfall') as string;
    return mode === 'list' ? 'list' : 'waterfall';
  }

  async setSyncedViewMode(context: common.UIAbilityContext, mode: string): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(SYNCED_VIEW_MODE_KEY, mode);
    await prefs.flush();
  }

  // ClipboardWatcher's lastSeenCount, kept across restarts. Synchronous for
  // the same reason as getAccentThemeSync: it must be restored before the
  // first "anything new on the clipboard?" check.
  getLastSeenClipCountSync(context: common.UIAbilityContext): number {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(LAST_SEEN_CLIP_COUNT_KEY, -1) as number;
  }

  async setLastSeenClipCount(context: common.UIAbilityContext, count: number): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(LAST_SEEN_CLIP_COUNT_KEY, count);
    await prefs.flush();
  }

  // What ClipLink last wrote to the clipboard or dealt with there (see
  // ClipboardWatcher), kept across restarts so a restart does not send it
  // back as a new copy. Synchronous like getLastSeenClipCountSync; '' when
  // none was saved.
  getLastWriteSync(context: common.UIAbilityContext): string {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(LAST_WRITE_KEY, '') as string;
  }

  async setLastWrite(context: common.UIAbilityContext, json: string): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(LAST_WRITE_KEY, json);
    await prefs.flush();
  }

  // Synchronous for the same reason as getAccentThemeSync: the first beacon
  // should already carry the chosen name, not the system's.
  getDeviceNameSync(context: common.UIAbilityContext): string {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(DEVICE_NAME_KEY, '') as string;
  }

  async setDeviceName(context: common.UIAbilityContext, name: string): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(DEVICE_NAME_KEY, name.trim());
    await prefs.flush();
  }

  // Synchronous so the first beacon and handshake already follow it. The
  // first run that has the setting stores what it starts as (see
  // autoConnectAtFirstRun), so it never changes behind the user's back.
  getAutoConnectSync(context: common.UIAbilityContext, hasPasscode: boolean): boolean {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    if (prefs.hasSync(AUTO_CONNECT_KEY)) return prefs.getSync(AUTO_CONNECT_KEY, false) as boolean;
    const initial: boolean = autoConnectAtFirstRun(hasPasscode);
    prefs.putSync(AUTO_CONNECT_KEY, initial);
    void prefs.flush();
    return initial;
  }

  setAutoConnect(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, AUTO_CONNECT_KEY, value);
  }

  // Synchronous because discovery must know it before its first beacon: a
  // hidden device would otherwise leak the start-up burst. Stored on the
  // first read, as getAutoConnectSync is, so a later default never changes it.
  getDiscoverabilitySync(context: common.UIAbilityContext): Discoverability {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    if (prefs.hasSync(DISCOVERABILITY_KEY)) return parseDiscoverability(prefs.getSync(DISCOVERABILITY_KEY, '') as string);
    prefs.putSync(DISCOVERABILITY_KEY, DEFAULT_DISCOVERABILITY);
    void prefs.flush();
    return DEFAULT_DISCOVERABILITY;
  }

  async setDiscoverability(context: common.UIAbilityContext, mode: Discoverability): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(DISCOVERABILITY_KEY, mode);
    await prefs.flush();
  }

  // Synchronous so the first start after the page shows already follows it.
  getBleFallbackSync(context: common.UIAbilityContext): boolean {
    const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    return prefs.getSync(BLE_FALLBACK_KEY, true) as boolean;
  }

  setBleFallback(context: common.UIAbilityContext, value: boolean): Promise<void> {
    return this.setBool(context, BLE_FALLBACK_KEY, value);
  }

  async getTailscaleIp(context: common.UIAbilityContext): Promise<string> {
    const prefs = await this.getPrefs(context);
    return prefs.getSync(TAILSCALE_IP_KEY, '') as string;
  }

  async setTailscaleIp(context: common.UIAbilityContext, ip: string): Promise<void> {
    const prefs = await this.getPrefs(context);
    prefs.putSync(TAILSCALE_IP_KEY, ip.trim());
    await prefs.flush();
  }
}
