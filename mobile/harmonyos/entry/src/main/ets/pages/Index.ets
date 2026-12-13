// Step 9 of the build order in ../../../../README.md: foreground-only
// lifecycle wiring + minimal real UI. Replaces the diagnostic dashboard
// steps 3-8 were built and verified against (that history is preserved in
// git log and README.md) with an actual app screen: a floating pill bottom
// nav (Synced / Devices / Me, Immersive Material per API 26.0.0's
// uiMaterial), edge-to-edge layout with manually-computed safe-area
// padding (see EntryAbility.ets for the full-screen window setup), elastic
// (Spring) over-scroll, and auto-connect to already-trusted peers as soon
// as their beacon is heard (the actual "foreground lifecycle" requirement
// - sync starts on its own when the app opens, no manual taps needed).
//
// Sync itself (steps 3, 8) is unchanged under the hood - this is a UI/
// orchestration layer on top of ClipboardWatcher, Discovery, TcpServer,
// PeerConnection, and SyncManager, all built and verified in earlier steps.

import hilog from '@ohos.hilog';
import { bundleManager, common, Want, WantAgent, wantConstant, wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { isPasteboardReadGranted, requestPasteboardRead } from '../clipboard/PasteboardPermission';
import { window, promptAction, curves, LengthMetrics, dragController, SymbolGlyphModifier, AnimatorResult } from '@kit.ArkUI';
import { HdsNavigation, HdsNavDestination, HdsNavDestinationTitleMode, HdsNavigationTitleMode, HdsNavigationTitleBarOptions, NavBarWidthRangeOptions,
  HdsNavigationMenuItemOptions, ScrollEffectType, TitleSize, hdsMaterial } from '@kit.UIDesignKit';
import { scanBarcode } from '@kit.ScanKit';
import { systemShare } from '@kit.ShareKit';
import { pdfService, PdfView, pdfViewManager } from '@kit.PDFKit';
import { filePreview } from '@kit.PreviewKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { image as imageKit } from '@kit.ImageKit';
import pasteboard from '@ohos.pasteboard';
import fs from '@ohos.file.fs';
import fileUri from '@ohos.file.fileuri';
import picker from '@ohos.file.picker';
import uiMaterial from '@ohos.arkui.uiMaterial';
import unifiedDataChannel from '@ohos.data.unifiedDataChannel';
import { accessibility } from '@kit.AccessibilityKit';
import { ClipboardWatcher } from '../clipboard/ClipboardWatcher';
import { DeviceIdentity } from '../identity/DeviceIdentity';
import { TrustStore, TrustedDevice } from '../identity/TrustStore';
import { BlockStore, BlockedDevice } from '../identity/BlockStore';
import { AutoConnectKeyStore } from '../identity/AutoConnectKeyStore';
import { autoConnectActive, autoConnectStep } from '../identity/AutoConnect';
import { DeviceSettings } from '../identity/DeviceSettings';
import { deviceFingerprint, effectiveDeviceName, getLocalDeviceName, normalizeDeviceName, shortDeviceId } from '../identity/DeviceName';
import { FileStore } from '../storage/FileStore';
import { FilePayload } from '../storage/FilePayload';
import {
  CaptureMode, CaptureVerdict, LastWrite, classifyOwnWrite, classifyRead, contentKey, filePrint, historyKeys, newestKeys, parseLastWrite,
  primeContentKeys, textPrint
} from '../storage/ContentPrint';
import { MAX_HISTORY_ITEMS } from '../storage/HistoryAccess';
import { safeFileName } from '../storage/FileNames';
import { pictureCacheFolder, pictureFileName } from '../storage/PictureNames';
import { SHARED_IN_EVENT, SharedIn, enqueueShares, intakePicked, removeQuietly, takePendingShares } from '../share/ShareIntake';
import { entryKey } from '../storage/DeletedEntries';
import { Discovery, PeerBeacon, sameBeacon } from '../networking/Discovery';
import { TcpServer, connectTcp } from '../networking/TcpTransport';
import { BLUETOOTH_ONLY, IpLinkGate } from '../networking/IpLinkGate';
import { HandshakeReport, PeerConnection, PeerVerdict, TcpSocketAdapter, TcpSocketConnectionAdapter, sameIdentityKey } from '../networking/PeerConnection';
import { PAIRING_ACTION_EVENT, PAIRING_ACTION_OPEN, PAIRING_ACTION_PARAM, PAIRING_ACTION_TRUST, PAIRING_ACTION_IGNORE, PAIRING_DEVICE_PARAM } from '../networking/PairingActions';
import { PAIRING_LINK_EVENT, takePendingPairingLink, unwrapPairingLink, wrapPairingLink } from '../networking/PairingLink';
import { QUIET_AFTER_IGNORED_MS, QUIET_AFTER_REMOVED_MS, QuietState, RequestQuiet } from '../networking/RequestQuiet';
import { DialFallback } from '../networking/DialFallback';
import { dialAnswer } from '../networking/DialAnswer';
import { SyncManager } from '../networking/SyncManager';
import { unixMillis } from '../networking/SyncProtocol';
import { BatchApplied, HeadApplied, SyncApplied } from '../networking/HistorySync';
import { StackBadge, StackChrome, StackedCard } from '../stack/StackedCard';
import { BAR_MIN_BYTES, DONE_HOLD_MS, FADE_MS, REDUCED_FADE_MS, TransferBar, TransferState } from '../stack/TransferBar';
import { PROGRESS_INTERVAL_MS, TransferUpdate } from '../networking/TransferProgress';
import { fileExtensionLabel } from '../stack/CardFooter';
import { PICTURE_SIDE_VP, PictureFlight, ZoomMorph, ZoomRect, contentShift, lerp, picturePlace, startScale, zoomHeight, zoomRadius, zoomRect, zoomScale } from '../stack/ZoomMorph';
import { BatchGroupTracker, BatchMember, BatchPlan, StackMotion, StackRow, buildRows, dissolveGroup, foldTwins, hiddenCount, placeBatch, placeQuiet, revealAnimates, settleGroup, staggerDelayMs, startInsetFraction, startPeekVp, twinIds } from '../stack/SyncedRows';
import { connection } from '@kit.NetworkKit';
import { signEntry, ClipboardEntry, canonicalTimestamp, entryNameOf } from '../crypto/Signing';
import { batchTags, EntryBatch, newBatchId } from '../crypto/EntryBatch';
import { ApplyResult } from '../clipboard/ClipboardApply';
import { resCount, resText } from '../i18n/Strings';
import { iconLabel } from '../ui/IconLabel';
import { ALL_DEVICES, DeviceTagged, KnownDevice, offersChoice, resolveDeviceFilter } from '../synced/DeviceSources';
import { DEVICES_TAB, ME_TAB, SYNCED_TAB } from '../synced/RootTabs';
import { bottomNavClearance, contentWidthVp, sidebarShown, sidebarWidthVp, syncedBottomClearance } from '../synced/ShellLayout';
import { DeviceFilterHost } from '../ui/DeviceFilterHost';
import { DEVICE_CHIPS_SLOT_HEIGHT, DeviceChipsParams } from '../ui/DeviceChipsSlot';
import { TitleBarSlot, withBottomSlot } from '../ui/TitleBarSlot';
import { MATERIAL_KEY, REDUCE_MOTION_KEY } from '../ui/Motion';
import { GlassPill } from '../ui/GlassPill';
import { tapHaptic } from '../ui/Haptics';
import { PictureZoom, SPRING_MS, ZoomView, lerpZoom, restingZoom, sameZoom, springAt } from '../ui/PictureZoom';
import { ONB_CONSENT, ONB_PERMISSIONS, ONB_WELCOME, OnboardingSheet, onboardingSheetOptions } from '../ui/onboarding/OnboardingSheet';
import { rootTabBarStyle, tabBarMaterial } from '../ui/TabBars';
import { ShellSidebar } from '../ui/ShellSidebar';
import { FilesSplit, FilesSplitMemo, stripGroupIds, flowSectionPlan, stripTileRadiusVp, stripTileVp } from '../synced/FilesMedia';
import { FlowSectionsKeeper } from '../ui/FlowSections';
import { FilesSection, StripFileFace, StripSourceLabel } from '../ui/FilesStrip';
import { fileGlyphFor } from '../ui/FileGlyph';
import { NearbyPeer, NearbyPeersMemo, PAIRING_MAX_WIDTH_VP, PAIRING_QR_MAX_WIDTH_VP, pairingQrCompact } from '../pairing/PairingModel';
import { PairingQrCard } from '../ui/pairing/PairingQrCard';
import { NearbyList } from '../ui/pairing/NearbyList';
import { PAIRING_ACTIONS_GAP, PAIRING_ACTIONS_HEIGHT, PairingActions } from '../ui/pairing/PairingActions';
import { PAIRING_NEARBY, PairingSwitchParams } from '../ui/pairing/PairingSwitch';
import { PAIRING_HEADER_SLOT_HEIGHT, makePairingHeaderSlot } from '../ui/pairing/PairingHeader';
import { DiscoverabilityBarParams, makeDiscoverabilityBar } from '../ui/pairing/DiscoverabilityBarSelect';
import { TitleBarStack, withStack } from '../ui/TitleBarStack';
import { DiscoverabilitySelect } from '../ui/DiscoverabilitySelect';
import { DEFAULT_DISCOVERABILITY, Discoverability } from '../identity/Discoverability';
import { StrangerVisibility } from '../networking/StrangerVisibility';
import { PairingRequestDialog } from '../ui/pairing/PairingRequestDialog';
import { AutoConnectPage } from '../ui/AutoConnectPage';
import socket from '@ohos.net.socket';
import { BleController } from '../ble/BleController';
import { makeBleController } from '../ble/BleAppWiring';
import { BleGate } from '../ble/BleGate';
import { isBluetoothGranted, requestBluetooth } from '../ble/BluetoothPermission';
import { BleKeyStore } from '../identity/BleKeyStore';
import { BleKeyExchange } from '../networking/BleKeyExchange';

const base64Helper = new util.Base64Helper();

// Must match Program.cs's own default TCP port (args[1], defaulting to
// "49000" when the tray launcher starts it - see DaemonLauncher.cs, which
// only ever passes the label, never a port override). On the LAN this
// constant is irrelevant - the real listening port is always exchanged
// live via the discovery beacon's tcpPort field. Off-LAN (see
// reconnectOffLanPeers/Program.cs's own off-LAN loop) there's no beacon to
// learn a real port from, so both platforms fall back to whatever they
// assume the other's default is - if these two numbers disagree, every
// off-LAN reconnect attempt silently dials the wrong port and never
// connects, with nothing in the log to say why.
const TCP_PORT = 49000;
// Discovery brought up this recently counts as fresh: a foreground right
// after a cold start does not restart it (see restartDiscovery).
const FRESH_DISCOVERY_MS = 1500;
// How long a failed start of discovery waits before the next try, doubling
// up to the maximum (see startDiscoveryOrRetry).
const DISCOVERY_RETRY_MIN_MS = 1000;
const DISCOVERY_RETRY_MAX_MS = 30000;
// How long a pairing dial waits, after the handshake, to see whether the
// other side kept the connection (Index's connectToAddress). Accepting
// sends history straight away, and its first byte counts, so the full wait
// normally means the other side is holding it as a pairing request.
const PEER_VERDICT_WAIT_MS = 3000;

// Visible via `hdc shell hilog` - unlike Windows's Console.WriteLine, this
// app previously had NO console-visible debug output for its networking
// layer at all (only the in-app Activity Log, which requires the user to
// manually read and relay back). This is the HarmonyOS equivalent of the
// [conn]/[file] logging Program.cs already has, for the exact same reason:
// diagnosing a live connection issue without guessing.
const NET_LOG_DOMAIN = 0x0001;
const NET_LOG_TAG = 'ClipLinkNet';
function netLog(msg: string): void {
  hilog.info(NET_LOG_DOMAIN, NET_LOG_TAG, '%{public}s', msg);
}

// How long a pairing request waits for an answer before it is ignored. A
// request can come from any device on the network at any time and only one is
// held at once (a second is turned away while it waits), so without this one
// unanswered request would keep every later one out. Its notification times out
// at the same moment.
const PAIRING_REQUEST_TTL_MS: number = 3 * 60 * 1000;
const PAIRING_NOTIFICATION_ID: number = 2001;
// How quickly a picture's byline fades as it is zoomed in or out.
const BYLINE_FADE_MS: number = 150;
// The zoom above which it is hidden.
const BYLINE_HIDE_ZOOM: number = 1.02;
// How long after the last finger lifts the picture waits to spring back (see
// pictureTouch): about three frames.
const SETTLE_GRACE_MS: number = 50;
// The first-launch sheet: how long after the page it rises, and the window
// width from which it sits in the middle rather than at the bottom.
const ONBOARDING_OPEN_DELAY_MS: number = 350;
const ONBOARDING_CENTER_MIN_VP: number = 600;
// How long a card or device row is held before its menu opens: under half the
// system's own long-press delay (bindContextMenu with ResponseType.LongPress
// has no setting for it, so the long press is read here and the menu is shown
// by it). A menu shown this way can't hand the touch on to the system's drag,
// so a synced card starts its own drag (see menuDrag).
const MENU_LONG_PRESS_MS: number = 210;
// How far a finger moves, after a card's long press, before the card is dragged.
const MENU_DRAG_DISTANCE_VP: number = 8;
// The one notification for items that arrive while the app is out of view
// (see notifyReceivedItem); each new item replaces it.
const RECEIVED_NOTIFICATION_ID: number = 2002;
// How much of a text item's first line a notification shows.
const NOTIFICATION_PREVIEW_CHARS: number = 60;

// A blocked device's card is dark gray in either theme, so it reads as
// switched off at a glance; its text is light to match.
const BLOCKED_CARD: string = '#FF3A3A3E';
const BLOCKED_TEXT: string = '#FFE3E3E8';
const BLOCKED_TEXT_MUTED: string = '#FFA9A9B2';

// Merged view of a device for the UI - could be trusted, discovered (via
// beacon), connected, or any combination. A device the user has never
// trusted but whose beacon we've heard is "discovered only"; a trusted
// device we haven't heard from recently is "trusted only".
// One item of a share or pick, read in and ready to sign (see syncShared).
interface OutgoingItem {
  type: string;
  content: string;
}

interface DeviceRow {
  deviceId: string;
  // What the device calls itself (the trust store's, else its latest
  // beacon's - see deviceRows), or null if it never said - see
  // deviceRowTitle.
  name: string | null;
  // Every address this peer is reachable at, de-duplicated: the LAN IP the
  // beacon actually arrived from, the address the beacon advertises (which
  // is the Tailscale/off-LAN one when set), and whatever the trust store
  // cached from pairing. Previously a single field, and the beacon's LAN
  // IP overwrote the stored one - so a device paired over Tailscale showed
  // only its LAN address, or vice versa.
  addresses: string[];
  address: string | null;
  trusted: boolean;
  discovered: boolean;
  tcpPort: number | null;
  connected: boolean;
  // Trusted here and linked, but the other device has not accepted yet - it may
  // still be asking its user. Not connected: nothing is exchanged until it does.
  waiting: boolean;
  // Blocked here: no request from it is shown and it is never dialled. It
  // stays listed, on its own dark gray card, so it can be unblocked.
  blocked: boolean;
  // The address the live connection runs over, only while there is one -
  // the one address the card shows (addresses is the full list, for the
  // detail screen).
  connectedAddress: string | null;
}

// A device without a known name is titled "Device XXXX·XXXX" - see
// shortDeviceId in DeviceName.ets.
function deviceRowTitle(row: DeviceRow): string {
  return row.name !== null ? row.name : shortDeviceId(row.deviceId);
}

// Fixed order for the Devices list: trusted before merely discovered, then
// by name (case-insensitive, named before unnamed), then by id. Nothing
// that changes on its own - last beacon, connection state, arrival order -
// takes part, so a device coming online never makes the list jump.
function compareDeviceRows(a: DeviceRow, b: DeviceRow): number {
  // Blocked ones last, out of the way.
  if (a.blocked !== b.blocked) return a.blocked ? 1 : -1;
  if (a.trusted !== b.trusted) return a.trusted ? -1 : 1;
  if (a.name !== null && b.name === null) return -1;
  if (a.name === null && b.name !== null) return 1;
  if (a.name !== null && b.name !== null) {
    const an: string = a.name.toLowerCase();
    const bn: string = b.name.toLowerCase();
    if (an !== bn) return an < bn ? -1 : 1;
  }
  return a.deviceId < b.deviceId ? -1 : (a.deviceId > b.deviceId ? 1 : 0);
}

// A single synced clipboard item for the list UI - built from a verified
// ClipboardEntry (see SyncManager.onEntryApplied), not a raw log line.
interface SyncedItem extends BatchMember, DeviceTagged {
  // Signature is unique per (content, type, deviceId, timestamp) - used as
  // the ForEach key below. `time` is deliberately truncated to HH:MM for
  // display and must NEVER be reused as a key: two copies from the same
  // source within the same minute would then collide on the same key,
  // and ArkUI would reuse the stale rendered node instead of updating its
  // text - the list visually "gets stuck" showing the first copy forever
  // even though new entries keep arriving and applying correctly. It is
  // entryKey(entry) - the Signature, for every signed entry - which is also
  // what Delete tombstones (see DeletedEntries.ets).
  id: string;
  type: string;
  // What its card shows. Empty for an image, and for a file with no usable
  // name: those get a word ("Image", "File") from a string resource when
  // they are drawn (see previewLabel), so it follows the language.
  preview: string;
  content: string; // full, untruncated - what "Copy content"/"Select text" act on
  // The device it came from. Its label is looked up when the byline is drawn
  // (sourceLabelFor), not stored: a name that arrives or changes later then
  // shows up on the items already in the list.
  deviceId: string;
  time: string;
  fromPeer: boolean;
  // The history_batch whose new entries this item arrived with, when that
  // brought two or more (see SyncedRows.ets): the group's cards are one stack
  // until the user opens it. '' for every other item. Memory only.
  groupId: string;
  // The same id for good, also once the stack is opened: the items that
  // arrived together stay together, right below the front card. Memory only.
  blockId: string;
  // The timestamp in canonical form, to place a batch's items by time.
  stamp: string;
  // Set on the members of a group a peer's history_head made, until the batch
  // behind it has come: the size the group will have (0 otherwise).
  expected: number;
  // What its content is (storage/ContentPrint.ets's contentKey), null for
  // none: the list shows one card per content (see SyncedRows.foldTwins).
  contentKey: string | null;
  // A picture's original name as its entry carries it (the entry's Name, see
  // entryNameOf), or null when it has none: what Save and Open suggest, after
  // pictureFileName has made it safe.
  pictureName: string | null;
}

// A card's content key, for foldTwins and twinIds.
function syncedItemKey(item: SyncedItem): string | null {
  return item.contentKey;
}

function twoDigits(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// An entry's time (UTC, .NET round-trip text) as HH:mm in this device's own
// time zone, as every other platform shows it. It used to be the UTC text's
// own HH:mm, so a copy at 14:30 in UTC+8 showed 06:30.
function localTimeLabel(timestamp: string): string {
  const millis: number = unixMillis(canonicalTimestamp(timestamp));
  if (millis === 0) return timestamp.slice(11, 16);
  const at: Date = new Date(millis);
  return `${twoDigits(at.getHours())}:${twoDigits(at.getMinutes())}`;
}

// Wire shape for QR/pasted pairing exchange - matches windows/ClipLink/Engine/
// Networking/IpcMessage.cs's PairingInfo record exactly (PascalCase field
// names, since that's what .NET's default JSON serializer emits), so a
// code generated by this device can be scanned by a future Windows-side
// scanner and vice versa - a code Windows shows (via its "Show My QR Code"
// dialog, or pasted raw) can be scanned by this device.
interface PairingInfo {
  PublicKey: string;
  Address?: string;
  // Optional: the device's display name. Codes from older builds lack it.
  Name?: string;
}

// How a dial to a peer ended (Index's connectToAddress):
//   'unreachable'    - no TCP connection at all: the other device is off,
//                      not on Tailscale / this network, or ClipLink isn't
//                      listening there.
//   'silent'         - it accepted the connection but never sent a
//                      handshake (ClipLink there is stuck, or it's not
//                      ClipLink on that port).
//   'refused'        - it hung up around the handshake: it has blocked
//                      this device or is holding its requests back for a
//                      while (RequestQuiet), or it's busy with another
//                      pairing request.
//   'connected'      - already paired; now connected.
//   'passcode'       - newly paired just now through matching passcodes.
//   'prompt'         - a new pairing awaiting Accept on this device.
//   'awaiting-other' - this device already trusts it, but it's holding the
//                      connection as a pairing request of its own.
//   'busy'           - this device is already showing another device's
//                      pairing request, so this one was dropped.
type DialOutcome = 'unreachable' | 'silent' | 'refused' | 'connected' | 'passcode' | 'prompt' | 'awaiting-other' | 'busy';

interface DialResult {
  // The address that got through, or every address tried if none did.
  address: string;
  outcome: DialOutcome;
}

// Passed to settingsSwitchRow as its ONLY argument, deliberately: ArkUI
// passes a @Builder's single object-literal parameter by reference, so a
// state variable read into `isOn` at the call site still refreshes the row.
// With several positional parameters they're passed by value and the
// switch would keep showing whatever it first rendered with.
interface SwitchRowOptions {
  title: Resource;
  isOn: boolean;
  icon: Resource;
  onChange: (isOn: boolean) => void;
  enabled?: boolean;
}

// settingsRow's single argument - same by-reference reasoning as
// SwitchRowOptions.
interface SettingsRowOptions {
  title: Resource;
  // Empty for "no value"; a Resource for a fixed word (On, Not set).
  value: ResourceStr;
  navigates: boolean;
  icon: Resource;
  onTap: () => void;
  // Red icon and label (a system trash symbol stands in for the baked-colour
  // icon, which can't be recoloured - see settingsRow).
  destructive?: boolean;
  // A system symbol drawn instead of `icon`, for a row whose symbol must
  // match the same action elsewhere (Auto connect on the pairing page).
  symbol?: Resource;
}

// One accent colour theme. Each colour resource has its own dark-mode shade
// in resources/dark/element/color.json.
interface ThemeOption {
  key: string;
  name: Resource;
  color: Resource;
}

const THEMES: ThemeOption[] = [
  { key: 'orange', name: $r('app.string.theme_orange'), color: $r('app.color.theme_orange') },
  { key: 'navy', name: $r('app.string.theme_navy'), color: $r('app.color.brand_blue') },
  { key: 'teal', name: $r('app.string.theme_teal'), color: $r('app.color.theme_teal') },
  { key: 'green', name: $r('app.string.theme_green'), color: $r('app.color.theme_green') },
  { key: 'rose', name: $r('app.string.theme_rose'), color: $r('app.color.theme_rose') },
  { key: 'violet', name: $r('app.string.theme_violet'), color: $r('app.color.theme_violet') },
];

// The first theme, orange, is the default: what an unset or no-longer-known
// stored key falls back to.
function themeFor(key: string): ThemeOption {
  const found: ThemeOption | undefined = THEMES.find((t: ThemeOption) => t.key === key);
  return found !== undefined ? found : THEMES[0];
}

// How far above bottomInsetVp the bottom glow reaches (about half the
// screen), how strong it is at the bottom edge, and how many colour stops
// trace its eased falloff (see Index's bottomGlow). Tall and faint, so it
// reads as a wash rather than a band.
// The Synced list's lane width range (vp). The list shows as many lanes as fit
// with each between these, so a card is never narrower than a phone's nor so
// wide that its text runs into one long line. The grid's cards are narrower,
// by design: one column per SYNCED_GRID_TRACK_VP of width.
// The clip list's side padding; the Files & media strip reaches over it.
const SYNCED_LIST_GUTTER_VP: number = 16;
const SYNCED_GRID_TRACK_VP: number = 200;
const SYNCED_LIST_LANE_MIN_VP: number = 400;
const SYNCED_LIST_LANE_MAX_VP: number = 640;
// When a page has room for a list beside its detail: the OS multi-device rule
// for a single/double-column layout (the page-layout guide, and what
// NavigationMode.AUTO_WITH_ASPECT_RATIO applies) - the window is at least
// 600vp wide and no taller than 1.2 times its width. A tablet held sideways
// qualifies; the same tablet held upright, or a phone, stays one column.
const SPLIT_MIN_WIDTH_VP: number = 600;
const SPLIT_MAX_ASPECT: number = 1.2;
// How much of the window the card pane takes in the Synced split (the rest is
// the preview), and the narrowest either pane is allowed to be dragged to.
const SYNCED_CARDS_PANE_FRACTION: number = 0.62;
const SPLIT_PANE_MIN_VP: number = 320;
// How far a finger may move on a card before it no longer counts as pressing
// it (see cardTouch).
const CARD_PRESS_MOVE_SLOP_VP: number = 10;
// A pressed card's size (clickEffect's MIDDLE level, which cards used before).
const CARD_PRESS_SCALE: number = 0.95;
// The list behind an opening item preview at full strength (see
// detailBackdrop): blurred by this radius and dimmed to this brightness. 24 vp
// leaves the cards as soft shapes with no readable text, like the system's
// frosted materials; 0.85 is about a 15% black veil, enough to push the list
// back without greying it out.
const DETAIL_BACKDROP_BLUR_VP: number = 24;
const DETAIL_BACKDROP_BRIGHTNESS: number = 0.85;
// The ids of the pages a card zooms over (see domRect): a card's place is
// measured from the top-left of its tab's page.
const SYNCED_PANE_DOM_ID: string = 'syncedPane';
// Slows the zoom down this many times, for checking it frame by frame on a
// phone (snapshot_display is far slower than a frame). 1 to ship.
const ZOOM_TEST_SLOW: number = 1;
const DEVICES_PANE_DOM_ID: string = 'devicesPane';
// The Devices split: the device list on the left takes this share, the
// selected device's detail the rest.
const DEVICES_LIST_PANE_FRACTION: number = 0.42;
// The widest a Me sub-screen's content (pairing, passcode, ...) is allowed to
// be: a form stretched across a tablet is hard to read, so it keeps a
// phone-like column and sits in the middle (the guide's indent layout).
const SUB_SCREEN_MAX_WIDTH_VP: number = 680;
// Settings metrics, shared by every Me row and card.
const SETTINGS_ICON_VP: number = 20;
const SETTINGS_ROW_MIN_VP: number = 52;
// The settings switch (see settingsSwitchRow).
const SWITCH_WIDTH_VP: number = 36;
const SWITCH_HEIGHT_VP: number = 24;
const SETTINGS_CARD_RADIUS_VP: number = 20;
// The website: the downloads for Windows, Android, HarmonyOS and iOS.
const WEBSITE_HOST: string = 'cliplink.uaena.io';
const WEBSITE_URL: string = 'https://cliplink.uaena.io/';
const GLOW_HEIGHT_ABOVE_INSET: number = 460;
const GLOW_OPACITY: number = 0.13;
const GLOW_STOPS: number = 8;

// Strength of Index's accentTint(), the fill of tinted secondary buttons -
// the same 20% as the sys.color.comp_emphasize_secondary it replaces.
const ACCENT_TINT_ALPHA: number = 0.2;

const IMAGE_FILE_EXTENSIONS: string[] = ['.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.heic', '.heif'];

// A 'file' entry is just "bytes with a name" at the wire level - whether it
// LOOKS like an image to the user only depends on its filename, not on the
// type tag. Image copying is common enough (Gallery/Files "Copy", or a
// Windows file-drop of a photo) that treating every one as an opaque
// undifferentiated file with no preview was a real gap, not a technicality.
function isImageFileName(name: string): boolean {
  const lower = name.toLowerCase();
  return IMAGE_FILE_EXTENSIONS.some(ext => lower.endsWith(ext));
}

// Extension -> MIME, via UDMF's own type table rather than a hand-rolled
// map. getTypeDescriptor is typed non-null but documented to return null
// for an unknown type id, hence the guard.
function mimeTypeForFileName(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0) return 'application/octet-stream';
  try {
    const typeId: string = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(fileName.substring(dot));
    const descriptor: uniformTypeDescriptor.TypeDescriptor = uniformTypeDescriptor.getTypeDescriptor(typeId);
    if (descriptor === null || descriptor === undefined) return 'application/octet-stream';
    const mimes: Array<string> = descriptor.mimeTypes;
    return mimes.length > 0 ? mimes[0] : 'application/octet-stream';
  } catch (e) {
    return 'application/octet-stream';
  }
}

// The UTD of a file by its name's extension, for the share sheet - which
// shows the right icon and offers the right apps for it. 'general.file' when
// the extension says nothing.
// A picture item's bytes and the name it is opened or saved under.
interface PictureFile {
  name: string;
  bytes: ArrayBuffer;
}

function utdForFileName(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0) return 'general.file';
  try {
    const typeId: string = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension(fileName.substring(dot));
    return typeId.length > 0 ? typeId : 'general.file';
  } catch (e) {
    return 'general.file';
  }
}

// 473.93 KB, 2.1 MB: a file's size as people read it.
function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(2)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

// What the preview shows of a file, by its name: a PDF is rendered, plain-text
// types are read, anything else gets a card with its name and size.
const TEXT_PREVIEW_EXTENSIONS: string[] = ['txt', 'md', 'log', 'json', 'csv', 'xml', 'yaml', 'yml', 'ini', 'conf', 'cfg'];
// How much of a text file the preview reads: the start is what you look at,
// and the whole of a large log would be slow to draw.
const TEXT_PREVIEW_MAX_BYTES: number = 256 * 1024;

type FilePreviewKind = 'pdf' | 'text' | 'other';

function filePreviewKindOf(fileName: string): FilePreviewKind {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0) return 'other';
  const ext: string = fileName.substring(dot + 1).toLowerCase();
  if (ext === 'pdf') return 'pdf';
  return TEXT_PREVIEW_EXTENSIONS.includes(ext) ? 'text' : 'other';
}

// The first TEXT_PREVIEW_MAX_BYTES of a file, as text ('' if it can't be read).
function readTextHead(path: string): string {
  let file: fs.File | null = null;
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buffer: ArrayBuffer = new ArrayBuffer(TEXT_PREVIEW_MAX_BYTES);
    const count: number = fs.readSync(file.fd, buffer);
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, count));
  } catch (e) {
    return '';
  } finally {
    if (file !== null) fs.closeSync(file);
  }
}

// The text a card shows for an entry. An image and a file with no usable
// name come back empty: the word for them ("Image", "File") is a string
// resource, added when the card is drawn (see Index's previewLabel), so a
// stored item never holds a translated string.
function previewFor(entry: ClipboardEntry): string {
  if (entry.Type === 'text') {
    return entry.Content.length > 80 ? `${entry.Content.slice(0, 80)}…` : entry.Content;
  } else if (entry.Type === 'image') {
    return '';
  } else if (entry.Type === 'file') {
    try {
      const payload = JSON.parse(entry.Content) as FilePayload;
      return safeFileName(payload.FileName, '');
    } catch (e) {
      return '';
    }
  }
  return entry.Content;
}

// The toast after a share to ClipLink (Index's syncShared): what went out
// and to how many devices, then anything that was skipped and why. Built
// from whole-sentence resources (and plural ones for the counts), so a
// translation can word and order each part its own way.
function shareOutcomeMessage(context: common.Context, files: number, texts: number, folders: number,
  unreadable: number, own: number, connected: number): string {
  const parts: string[] = [];
  if (files + texts > 0) {
    const what: string = files === 0
      ? resText(context, $r('app.string.share_what_text'))
      : (texts === 0
        ? resCount(context, $r('app.plural.share_what_files'), files)
        : resCount(context, $r('app.plural.share_what_files_and_text'), files));
    parts.push(connected > 0
      ? resText(context, $r('app.string.share_shared'), what, resCount(context, $r('app.plural.devices_count'), connected))
      : resText(context, $r('app.string.share_added'), what));
  }
  if (folders > 0) parts.push(resCount(context, $r('app.plural.share_folders_skipped'), folders));
  if (unreadable > 0) parts.push(resCount(context, $r('app.plural.share_unreadable'), unreadable));
  if (own > 0) {
    parts.push(own === 1 && parts.length === 0
      ? resText(context, $r('app.string.item_already_in_cliplink'))
      : resCount(context, $r('app.plural.share_own_items'), own));
  }
  if (parts.length === 0) return resText(context, $r('app.string.share_nothing'));
  // Pairwise through a resource, rather than parts.join(' '): how sentences
  // are separated is the language's business too.
  let message: string = parts[0];
  for (let i = 1; i < parts.length; i++) {
    message = resText(context, $r('app.string.share_join'), message, parts[i]);
  }
  return message;
}

// Full-text view for the synced-item long-press menu's "Select text" option.
// A dialog rather than making the list card's own Text selectable in place,
// since the card only ever shows an 80-char preview - this shows the whole
// content, and .copyOption(LocalDevice) is what actually turns on ArkUI's
// native long-press-to-select-a-range behavior on a Text component.
@CustomDialog
struct SelectTextDialog {
  // Optional rather than a bare declaration: the framework injects this at
  // construction time (see showSelectTextDialog below, which never passes
  // it explicitly), but DevEco's Previewer linter
  // (mandatory-default-value-for-local-initialization) doesn't know that
  // and flags any non-optional field with no default - marking it optional
  // is what its own "correct code" examples do for exactly this case.
  controller?: CustomDialogController;
  content: string = '';

  build() {
    Column({ space: 12 }) {
      Scroll() {
        Text(this.content).fontSize(14).copyOption(CopyOptions.LocalDevice)
      }
      .width('100%')
      .constraintSize({ maxHeight: 320 })

      Button() {
        iconLabel({ icon: $r('sys.symbol.xmark'), label: $r('app.string.common_close'), color: $r('sys.color.font_primary') })
      }
      .height(40)
      .backgroundColor($r('sys.color.comp_background_tertiary'))
      .onClick(() => { tapHaptic(); this.controller?.close(); })
    }
    .width('100%')
    .padding(16)
  }
}

// PDF Kit is missing on some devices (the tablet emulator among them): there the PdfView module fails to load and
// the whole page crashed the moment a PDF was previewed. Without it a PDF gets the ordinary file card.
const PDF_KIT_PRESENT: boolean = canIUse('SystemCapability.OfficeService.PDFService.Core');

// A PDF shown in the app with PDF Kit's PdfView: scrollable and zoomable, so
// the preview of a PDF is the PDF itself, with opening it in another app one
// tap away in the title bar. It loads the stored file by its path (the name
// has no extension, which the loader does not need) and loads again if the path
// changes - the preview pane of the split layout shows whichever item is
// selected.
@Component
struct PdfPreviewPane {
  @Prop @Watch('onPathChanged') filePath: string = '';
  @State failed: boolean = false;
  private controller: pdfViewManager.PdfController = new pdfViewManager.PdfController();
  private loadGeneration: number = 0;

  aboutToAppear(): void {
    void this.load();
  }

  aboutToDisappear(): void {
    try {
      this.controller.releaseDocument();
    } catch (e) {
      // nothing was loaded
    }
  }

  onPathChanged(): void {
    void this.load();
  }

  private async load(): Promise<void> {
    const generation: number = ++this.loadGeneration;
    this.failed = false;
    try {
      const result: pdfService.ParseResult = await this.controller.loadDocument(this.filePath);
      if (generation !== this.loadGeneration) return;
      if (result !== pdfService.ParseResult.PARSE_SUCCESS) {
        this.failed = true;
        return;
      }
      this.controller.setPageLayout(pdfService.PageLayout.LAYOUT_SINGLE);
      this.controller.setPageContinuous(true);
    } catch (e) {
      if (generation === this.loadGeneration) this.failed = true;
    }
  }

  build() {
    Stack() {
      PdfView({
        controller: this.controller,
        pageFit: pdfService.PageFit.FIT_WIDTH,
        showScroll: true
      })
        .width('100%')
        .height('100%')
      if (this.failed) {
        Text($r('app.string.file_preview_failed'))
          .fontSize(14)
          .fontColor($r('sys.color.font_secondary'))
          .textAlign(TextAlign.Center)
          .padding(24)
      }
    }
    .width('100%')
    .height('100%')
  }
}

// Where a revealed card of an opened stack is drawn relative to its place: offset
// by (dx, dy) vp and scaled, at an opacity (see Index.expandStack).
class RevealMotion {
  id: string;
  dx: number;
  dy: number;
  scale: number;
  opacity: number;

  constructor(id: string, dx: number, dy: number, scale: number, opacity: number) {
    this.id = id;
    this.dx = dx;
    this.dy = dy;
    this.scale = scale;
    this.opacity = opacity;
  }
}

// A component's place on the screen, in vp.
class RectVp {
  x: number;
  y: number;
  w: number;
  h: number;

  constructor(x: number, y: number, w: number, h: number) {
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
  }
}

// The Me tab's screens (its stack's routes).
type MeScreen = 'main' | 'autoconnect' | 'network' | 'devicename';

@Entry
@Component
struct Index {
  @State @Watch('refreshDeviceChoices') ownDeviceId: string = '';
  @State @Watch('refreshDeviceChoices') receivedBeacons: PeerBeacon[] = [];
  @State @Watch('refreshDeviceChoices') trustedDevices: TrustedDevice[] = [];
  @State pendingChange: boolean = false;
  @State @Watch('refreshDeviceChoices') syncedItems: SyncedItem[] = [];
  // The device Synced is narrowed to (a device chip, or a sidebar row on a
  // wide window); ALL_DEVICES for every device. A device that is no longer a
  // source (see deviceSources) puts it back to All (refreshDeviceChoices).
  @State @Watch('refreshDeviceChoices') syncedDeviceFilter: string = ALL_DEVICES;
  // The cached source and narrowed lists, the chips' and sidebar's choices and
  // the title bars' chip slots.
  private deviceFilter: DeviceFilterHost<SyncedItem, TrustedDevice> = new DeviceFilterHost<SyncedItem, TrustedDevice>();
  // Files whose bytes are arriving (or failed to), by lowercase hash: what
  // each one's bar shows (see stack/TransferBar.ets). A plain Map, never
  // state: a report changes the TransferState's own fields and redraws only
  // its bars. Whether a file has one decides how its card is drawn (see
  // isArriving), so adding or removing one goes through arrivalsChanged.
  private transfers: Map<string, TransferState> = new Map<string, TransferState>();
  // Counts arrivalsChanged calls, for what is built by whether a file is
  // arriving and is not rebuilt by syncedItems (see fileDetailItems).
  @State arrivalsVersion: number = 0;
  // Refreshes the bars while bytes arrive (see startTransferTicker).
  private transferTickerId: number = -1;
  // Ids of items listed before their bytes came (see onEntryWaiting): their
  // arrival is still news when the bytes are stored.
  private listedEarly: Set<string> = new Set<string>();
  // The system's "reduce animations" setting (see aboutToAppear): a stack then
  // opens with short fades only.
  @State reduceMotion: boolean = false;
  private onAnimationReduce = (reduce: boolean): void => {
    this.reduceMotion = reduce;
    AppStorage.setOrCreate<boolean>(REDUCE_MOTION_KEY, reduce);
  };
  // The batch groups of this session, and the ones a history_head started.
  private batchGroups: BatchGroupTracker = new BatchGroupTracker();
  // For a moment after they appear, the rows that animate in (see rowTransition):
  // a stack that just arrived (by its front item's id), and the items an
  // opened stack revealed (by id, to their place behind the front card).
  private freshStacks: Set<string> = new Set<string>();
  // A stack the user opened: its items are real cards that slide out from where
  // the stack's layers were (see expandStack). Each is hidden (in
  // revealMotions) until it has been laid out, and then offset (by dx, dy and a
  // scale) back to where the layer was, and sliding to its place.
  @State revealMotions: RevealMotion[] = [];
  // The front card of that stack: above its items while they slide.
  @State revealFrontId: string = '';
  // The ones of them that have faded in (the others are invisible: a card
  // fades in as it slides out from under the front card).
  @State revealVisible: string[] = [];
  private revealPending: Map<string, number> = new Map<string, number>();
  private revealStarts: Map<string, RevealMotion> = new Map<string, RevealMotion>();
  private revealStretch: number = 0;
  private revealPeekRoom: number = 0;
  private revealTimer: number = -1;
  private revealSafetyTimer: number = -1;
  // The stack opened last, and what each of its items was (by id, to the size
  // it expected), so it can be put back (see collapseStack).
  private openedStackGroup: string = '';
  private openedStack: Map<string, number> = new Map<string, number>();
  // Cards that have just come in, by id: they scale up from small (see
  // rowTransition) while the cards around them slide into their new places.
  private freshItems: Set<string> = new Set<string>();
  // buildRows' answer for the list it was last asked about (see syncedRows).
  private rowsSource: SyncedItem[] | null = null;
  private rowsCache: StackRow<SyncedItem>[] = [];
  private rowsByFront: Map<string, StackRow<SyncedItem>> = new Map<string, StackRow<SyncedItem>>();
  // How many items the cards stand for (a stack counts each of its items).
  private rowsItemCount: number = 0;
  // The (narrowed) list as the "Files & media" strip's items and the cards'
  // (see FilesMedia): the same two arrays until that list changes.
  private filesSplitMemo: FilesSplitMemo<SyncedItem> = new FilesSplitMemo<SyncedItem>();
  // The Pair a device screen's Nearby rows: beacons from devices neither
  // paired nor blocked, the same array until one of those lists is replaced.
  private nearbyMemo: NearbyPeersMemo<TrustedDevice, BlockedDevice> = new NearbyPeersMemo<TrustedDevice, BlockedDevice>(
    (t: TrustedDevice) => t.publicKey, (b: BlockedDevice) => b.deviceId, sameIdentityKey, deviceFingerprint);
  // The grid's sections: the strip full width on top, the cards under it. One
  // per place the grid is built (one column, split), each started afresh when
  // its WaterFlow goes, so a new WaterFlow is always given every section.
  private flowSectionsSingle: FlowSectionsKeeper = new FlowSectionsKeeper(10);
  private flowSectionsSplit: FlowSectionsKeeper = new FlowSectionsKeeper(10);
  // The strip's tiles folded away under its header (a tap on the header).
  @State filesCollapsed: boolean = false;
  @State immersiveSupported: boolean = false;
  @State @Watch('refreshDeviceChoices') connectedCount: number = 0;
  // Counts every change to the links (one coming up, answering, going away), so the
  // device rows redraw for a device that is linked but has not accepted yet - the
  // connected count alone does not change for that.
  @State @Watch('refreshDeviceChoices') linkChanges: number = 0;
  @State topInsetVp: number = 0;
  @State bottomInsetVp: number = 0;
  // Window height, for placing the bottom glow's colour stops (see
  // bottomGlow) - a gradient's stops are fractions of the page's height.
  @State windowHeightVp: number = 0;
  // Window width, for the responsive layouts (see isSplitLayout and the
  // list/grid/Me columns): kept from the same windowSizeChange listener that
  // keeps the height, so rotation, split screen and free-window resizing all
  // re-lay the page out.
  @State windowWidthVp: number = 0;
  // The Synced pane's own width (the whole window in one column, the card
  // pane in the split), measured: the grid's column count follows it.
  @State syncedPaneWidthVp: number = 0;
  // The card under the finger, and the card whose long-press menu is open
  // (see cardFillFor); '' when there is none.
  @State pressedCardKey: string = '';
  @State menuCardKey: string = '';
  // The card whose menu has finished opening, and a drag asked for while it
  // was still opening (see menuDrag).
  private menuOpenKey: string = '';
  // The card whose long press opened its menu during the current touch.
  private longPressKey: string = '';
  private menuDragPending: SyncedItem | null = null;
  private menuDragPointer: number = 0;
  // The card whose menu a long press has just asked for (see MENU_LONG_PRESS_MS).
  @State menuShownKey: string = '';
  private touchStartX: number = 0;
  private touchStartY: number = 0;
  // The Devices list pane's measured width: the add-device button sits at
  // its bottom-right corner in the split.
  @State devicesPaneWidthVp: number = 0;
  // Light/dark, kept in AppStorage by EntryAbility. Colours that get an
  // alpha applied in code (see colorWithAlpha) are resolved from their
  // resources per mode, so they must re-resolve when this flips.
  @StorageProp('colorMode') @Watch('onColorModeChanged') colorMode: number = -1;
  // The system language, kept in AppStorage by EntryAbility. Read by str()/
  // countStr() so text built in code while the page is drawn (a count in a
  // label) is built again when the language changes. $r(...) text needs
  // nothing: the framework re-resolves it itself.
  @StorageProp('language') @Watch('refreshDeviceChoices') language: string = '';
  @State currentTabIndex: number = 0;
  @State myPairingPayload: string = '';
  @State hasPassphrase: boolean = false;
  // Auto connect (identity/AutoConnect.ets): the stored switch, and whether
  // it was just flipped on without a passcode and is asking for one.
  @State autoConnectOn: boolean = false;
  @State autoConnectAsking: boolean = false;
  @State passphraseInput: string = '';
  // Manually-entered tailnet address for this device - see DeviceSettings.ets
  // for why this can't be auto-detected on HarmonyOS the way Windows does.
  @State tailscaleIp: string = '';
  @State savingTailscaleIp: boolean = false;
  // This device's display name (see DeviceName.ets): the system's, and the
  // user's saved override ('' = use the system's). ownDeviceName() picks.
  @State systemDeviceName: string = '';
  @State deviceNameOverride: string = '';
  // What's typed on the Device name screen, saved by saveDeviceName.
  @State deviceNameInput: string = '';
  @State savingDeviceName: boolean = false;
  // This app's versionName / versionCode (app.json5), read once from the
  // installed package for the Me page's version line. Only the data is kept,
  // not the finished "Version ..." text, so the label follows a language change.
  private appVersionName: string = '';
  // Mirror of DeviceSettings.getAutoApply, pushed into SyncManager too.
  @State autoApply: boolean = true;
  // "Notify about new items" (see notifyReceivedItem), and how many arrived
  // since the app was last in view - what the notification counts.
  @State notifyReceived: boolean = false;
  private unseenReceived: number = 0;
  // "Auto-send clipboard in foreground": on open and on each copy while ClipLink
  // is in front (see captureOnOpen). autoCaptureWanted is the stored
  // choice; autoCapture is what is true now - wanted AND the system has
  // granted READ_PASTEBOARD (which the user can take away in Settings).
  @State autoCapture: boolean = false;
  private autoCaptureWanted: boolean = true;
  private captureBusy: boolean = false;
  // The on-open capture's read failed (the window not in front yet, say) and
  // was tried again once since the app last came forward.
  private captureRetried: boolean = false;
  // A copy that came while captureBusy: captureOnOpen runs again after.
  private captureQueued: boolean = false;
  // DeviceSettings.getNoticeNewCopies - see onPageShow.
  @State noticeOnOpen: boolean = true;
  // DeviceSettings.getAccentThemeSync - a key from THEMES, see accent().
  @State @Watch('onAccentThemeChanged') accentTheme: string = '';
  // Appearance: the bottom glow (see bottomGlow) and how see-through card
  // surfaces are, 0-100% (see cardFill).
  @State bottomGlowOn: boolean = true;
  // 35% until the saved value is read (DeviceSettings' default, the same on every platform).
  @State cardTransparency: number = 35;
  private readonly themes: ThemeOption[] = THEMES;
  // Resolved ARGB per `${colorMode}:${resource id}` - see resolveColor.
  private resolvedColors: Map<string, number> = new Map();
  // This device's own IPv4 addresses, for the Device card (Android shows the
  // same list).
  @State localAddresses: string[] = [];
  @State passcodeChanging: boolean = false;
  @State settingPassphrase: boolean = false;
  // Which synced item (by id) is open in the full-screen detail view - a tap
  // (not long-press) sets this, and the tapped card zooms into the detail
  // view (see openItemDetail/zoomFrame below).
  @State selectedItemId: string = '';
  // How far the list behind the one-column item preview is blurred and
  // dimmed: 0 not at all, 1 fully (DETAIL_BACKDROP_*). It changes in the same
  // animateTo as the preview's zoom (openItemDetail/closeItemDetail), so it
  // moves with the card; it is 1 exactly while 'itemDetail' is open.
  @State detailBackdrop: number = 0;
  // The same for the device list behind an open device (openDeviceDetail).
  @State deviceBackdrop: number = 0;
  // The zooms the item preview and a device's detail open and close with (see
  // ZoomMorph and zoomFrame). Separate, so one tab's closing zoom can never
  // be taken over by the other's opening one.
  @State itemZoom: ZoomMorph = new ZoomMorph();
  // The item the preview was opened on, kept while it closes: deleting the
  // open item (here or by a peer) takes it out of syncedItems before the close
  // starts, and the preview must still have something to shrink away.
  @State zoomedItem: SyncedItem | null = null;
  @State deviceZoom: ZoomMorph = new ZoomMorph();
  // Each zoom's picture of the tapped card (and of its picture, if it has one),
  // by 'item'/'device' and 'itemPic'. Kept out of @State: a PixelMap must
  // reach Image as itself, not behind an observing proxy. ZoomMorph's
  // snapVersion is what rebuilds the view when one changes.
  private zoomShots: Map<string, imageKit.PixelMap> = new Map<string, imageKit.PixelMap>();
  // The page height each tab's zoom fills, beside syncedPaneWidthVp and
  // devicesPaneWidthVp.
  private syncedPaneHeightVp: number = 0;
  private devicesPaneHeightVp: number = 0;
  // List vs 2-column WaterFlow grid for the Synced tab - toggled by the
  // title bar's menu icon (see syncedTitleBar). The choice is kept across
  // launches (read in aboutToAppear, written by the toggle).
  @State syncedViewMode: string = 'waterfall';
  // The preview picture's zoom and pan (see PictureZoom, which works them
  // out from the gestures). Reset on every open and close, so a zoom never
  // carries over onto the next item.
  @State imageZoomScale: number = 1;
  @State imageOffsetX: number = 0;
  @State imageOffsetY: number = 0;
  private pictureZoom: PictureZoom = new PictureZoom();
  // Fingers on the preview now: the spring back waits for the last to lift.
  private pictureFingers: number = 0;
  // The Paste pill's measured size, for the glass under it (see pasteDock).
  @State pasteDockWidth: number = 0;
  @State pasteDockHeight: number = 0;
  // The short wait between the last finger lifting and the spring back (see
  // pictureTouch), while it runs.
  private settleTimer: number = -1;
  // The spring back, while it runs (see settleZoom).
  private zoomSpring: AnimatorResult | null = null;
  // Which Me screen is showing - a real separate screen per section rather
  // than one combined page, per request.
  @State meScreen: MeScreen = 'main';
  // A connection that completed the full authenticated handshake but whose
  // peer wasn't already trusted - only resolved by the user tapping
  // Accept/Reject on the prompt this drives (see
  // acceptPairing/rejectPairing). Not @State: PeerConnection
  // itself doesn't need reactive tracking, only the two id/address strings
  // that drive the prompt's UI do.
  @State pendingPairingPeerId: string = '';
  @State pendingPairingAddress: string = '';
  private pendingPairingConn: PeerConnection | null = null;
  // What the waiting request's device calls itself, for its notification.
  private pendingPairingName: string | null = null;
  // The alert for the waiting request has been put up (so coming back to the
  // app does not put up a second one). A request that arrived while the app
  // was away only got a notification, and gets its alert on return.
  private pairingDialogShown: boolean = false;
  // The dialog on screen for it, so whatever ends the request can close it.
  private pairingDialog: CustomDialogController | null = null;
  private pairingExpiryTimerId: number = -1;
  // False while the app is out of view: a request then goes to a
  // notification instead of a dialog nobody can see.
  private appVisible: boolean = true;
  // Blocked devices, mirrored from BlockStore. State, so a card turns dark
  // gray the moment its device is blocked.
  @State blockedDevices: BlockedDevice[] = [];
  private blockStore: BlockStore = new BlockStore();
  // The device whose detail screen is open ('' when none).
  @State openDeviceId: string = '';
  private deviceDetailScroller: Scroller = new Scroller();
  // The address each live connection runs over, for the Devices list.
  private connectionAddresses: Map<string, string> = new Map<string, string>();
  @State pairByAddressInput: string = '';
  @State pairingInProgress: boolean = false;

  private watcher: ClipboardWatcher = new ClipboardWatcher();
  private discovery: Discovery = new Discovery();
  // When discovery last came up (see restartDiscovery); 0 until it has.
  private discoveryUpAtMs: number = 0;
  // A start of discovery waiting to be tried again (see startDiscoveryOrRetry).
  private discoveryRetryTimerId: number = -1;
  private tcpServer: TcpServer = new TcpServer();
  // Debug builds: no IP peer links, Bluetooth only (see IpLinkGate).
  private ipLinks: IpLinkGate = new IpLinkGate(BLUETOOTH_ONLY, (message: string) => { netLog(message); });
  private trustStore: TrustStore = new TrustStore();
  // Gated by Auto connect: off, every proof and check sees no passcode.
  private passphraseKeyStore: AutoConnectKeyStore = new AutoConnectKeyStore();
  private deviceSettings: DeviceSettings = new DeviceSettings();
  private mainWindow: window.Window | null = null;
  private onAvoidAreaChange = (data: window.AvoidAreaOptions): void => {
    if (data.type !== window.AvoidAreaType.TYPE_SYSTEM) return;
    this.topInsetVp = px2vp(data.area.topRect.height);
    this.bottomInsetVp = px2vp(data.area.bottomRect.height);
  };
  private onWindowSizeChange = (size: window.Size): void => {
    this.windowHeightVp = px2vp(size.height);
    this.windowWidthVp = px2vp(size.width);
    this.followPairingLayout();
  };
  private syncManager: SyncManager | null = null;
  // The Bluetooth LE fallback (see ble/BleController.ets): foreground only, like TCP.
  private bleKeys: BleKeyStore = new BleKeyStore();
  private bleKeyExchange: BleKeyExchange =
    new BleKeyExchange(this.bleKeys, () => { this.bleController?.keysChanged(); },
      (deviceId: string) => this.isTrustedNow(deviceId), (message: string) => { netLog(message); });
  private bleController: BleController | null = null;
  // Starts and stops it: the Me switch, the permission and the page in view.
  private bleGate: BleGate = new BleGate((message: string) => { netLog(message); });
  @State bleSwitchOn: boolean = false;
  private fileStore: FileStore | null = null;
  // "Share to ClipLink" (see drainPendingShares): true while a batch is
  // being synced, and the eventHub listener EntryAbility's shares wake.
  private sharesDraining: boolean = false;
  // A Trust or Ignore button on the pairing notification (see
  // postPairingNotification). Each names the request it was posted for and
  // acts only if that is still the one waiting: a stale one cannot answer
  // whoever asked next. 'open' (the notification itself) only brings the
  // app up, and onPageShow then puts the request on screen.
  private onPairingAction = (action: string, deviceId: string): void => {
    if (this.pendingPairingConn === null || !sameIdentityKey(this.pendingPairingPeerId, deviceId)) return;
    if (action === PAIRING_ACTION_TRUST) {
      void this.acceptPairing(deviceId);
    } else if (action === PAIRING_ACTION_IGNORE) {
      this.rejectPairing(deviceId);
    }
  };

  private onSharedIn = (): void => {
    void this.drainPendingShares();
  };
  // A scanner read another device's pairing QR code and opened ClipLink with it.
  private onPairingLinkEvent = (): void => {
    void this.drainPairingLink();
  };
  // Devices whose pairing requests are held back for a while - see RequestQuiet.
  private requestQuiet: RequestQuiet = new RequestQuiet();
  // Trusted devices that should have dialled this one and have not - see DialFallback.
  private dialFallback: DialFallback = new DialFallback();
  private connectingTo: Set<string> = new Set();
  private offLanReconnectTimerId: number = -1;
  // Real Navigation/NavDestination stacks, one per tab that needs its own
  // sub-navigation. Immersive material (systemMaterial) is only rendered by
  // the system inside a Navigation/NavDestination title bar (or a
  // BarPosition.End Tabs bottom bar) - confirmed against Huawei's own
  // @ohos.arkui.uiMaterial reference (updated 2026-09-20): "其他组件仅在
  // Navigation/NavDestination标题栏...中生效。在其他区域中设置沉浸光感效果不生效"
  // ("all other components only take effect inside a Navigation/
  // NavDestination title bar... elsewhere, setting it has no effect at
  // all"). A plain Button anywhere else - which is what every back button
  // here used to be - can NEVER show this effect, regardless of styling.
  // Two separate stacks (not one shared) since the Synced tab's list<->
  // detail navigation and the Me tab's main<->sub-screen navigation are
  // fully independent of each other.
  private syncedNavStack: NavPathStack = new NavPathStack();
  private meNavStack: NavPathStack = new NavPathStack();
  // Devices used to be the one tab with no Navigation at all - just a
  // Column with its title in normal flow, which is why its content could
  // never scroll behind anything and its header had no material. It gets
  // the same stack/destination treatment as the other two now.
  private devicesNavStack: NavPathStack = new NavPathStack();
  // The Synced tab's split layout has its own stack: the preview is its only
  // route, always on show, so nothing here has to be kept in step with
  // syncedNavStack (the one-column layout's list -> preview stack).
  private syncedSplitStack: NavPathStack = new NavPathStack();
  // The same for Devices: the selected device's detail is the one route.
  private devicesSplitStack: NavPathStack = new NavPathStack();
  // One Scroller per scrollable that sits under an HDS title bar, handed to
  // that page's bindToScrollable. The gradient blur is driven by the bound
  // scroller's offset, so it must be the exact instance the List/Scroll/
  // WaterFlow was constructed with - a fresh Scroller would leave the bar
  // with nothing to react to and the blur would never fade in.
  private syncedListScroller: Scroller = new Scroller();
  private syncedFlowScroller: Scroller = new Scroller();
  private detailScroller: Scroller = new Scroller();
  private devicesScroller: Scroller = new Scroller();
  private meMainScroller: Scroller = new Scroller();
  private nearbyScroller: Scroller = new Scroller();
  private pairingQrScroller: Scroller = new Scroller();
  // Auto connect's page opened from Me, and the one opened from pairing.
  private autoConnectMeScroller: Scroller = new Scroller();
  private autoConnectPairScroller: Scroller = new Scroller();
  private networkScroller: Scroller = new Scroller();
  private deviceNameScroller: Scroller = new Scroller();
  // Deterministic for a given (key, deviceId) pair - computed once whenever
  // the passphrase changes (or at startup, if one was already set) and
  // reused on every beacon tick, rather than re-deriving it every 2 seconds.
  // Discovery.start()'s getProof callback is synchronous (it runs inside a
  // setInterval tick), but computing an HMAC via cryptoFramework is async -
  // this cache is what bridges the two.
  private cachedProof: string | null = null;
  private passphraseStateGen: number = 0;
  // Bumped by every Clear. A Set that started before it (its PBKDF2 takes
  // seconds) drops its key instead of storing it afterwards, which would
  // quietly undo the Clear - see setPassphrase.
  private passphraseClearGen: number = 0;
  // The privacy policy was agreed to (see startServices). False until the
  // stored answer says otherwise: an unreadable answer means asking again.
  @State privacyAgreed: boolean = false;
  private servicesStarted: boolean = false;
  // The first-launch sheet (ui/onboarding): on screen, its step, and what the
  // permissions step shows as already allowed.
  @State onboardingShown: boolean = false;
  @State onboardingStep: number = ONB_WELCOME;
  @State onbClipboardAllowed: boolean = false;
  @State onbNotifyAllowed: boolean = false;
  @State onbBluetoothAllowed: boolean = false;

  aboutToAppear(): void {
    this.immersiveSupported = uiMaterial.isImmersiveMaterialSupported();
    // For the components that draw glass themselves (chips, sidebar rows).
    AppStorage.setOrCreate<boolean>(MATERIAL_KEY, this.immersiveSupported);
    this.deviceFilter.attach(this.getUIContext(), (id: string) => { this.selectDeviceFilter(id); });
    this.pairingSwitch.onPick = (index: number) => { this.pickPairingView(index); };
    this.pairingSwitch.accent = this.accent();
    this.discoverabilityBar.onPick = (mode: Discoverability) => { void this.strangers.pickMode(mode); };
    this.discoverabilityBar.accent = this.accent();
    this.discoverabilityBar.tint = this.accentTint();
    this.pairingSlot = makePairingHeaderSlot(this.getUIContext(), this.pairingSwitch);
    this.pairingBarStack = makeDiscoverabilityBar(this.getUIContext(), this.discoverabilityBar);
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      // First, before this run stores anything: it tells an upgrade from a fresh install.
      this.privacyAgreed = this.deviceSettings.getPrivacyAgreedSync(ctx);
      this.deviceSettings.settleNotifyReceivedSync(ctx);
      this.accentTheme = this.deviceSettings.getAccentThemeSync(ctx);
      this.bottomGlowOn = this.deviceSettings.getBottomGlowSync(ctx);
      this.cardTransparency = this.deviceSettings.getCardTransparencySync(ctx);
      this.syncedViewMode = this.deviceSettings.getSyncedViewModeSync(ctx);
      this.deviceNameOverride = this.deviceSettings.getDeviceNameSync(ctx);
      this.autoConnectOn = this.deviceSettings.getAutoConnectSync(ctx, this.passphraseKeyStore.hasPassphraseSync(ctx));
      this.passphraseKeyStore.enabled = this.autoConnectOn;
    } catch (e) {
      // unreadable prefs - keep the defaults
    }
    // Its own try, before discovery starts (in the key lookup below): a
    // stored Off must hold even if another setting fails to read, or a hidden
    // device would leak its first beacons.
    try {
      this.discoverability = this.deviceSettings.getDiscoverabilitySync(getContext(this) as common.UIAbilityContext);
    } catch (e) {
      // unreadable - stays On, as every build before the setting
    }
    this.discoverabilityBar.mode = this.discoverability;
    try {
      this.reduceMotion = accessibility.isAnimationReduceEnabledSync();
      AppStorage.setOrCreate<boolean>(REDUCE_MOTION_KEY, this.reduceMotion);
      accessibility.onAnimationReduceStateChange(this.onAnimationReduce);
    } catch (e) {
      // no such setting here - animations stay on
    }
    this.readAppVersion();

    // Initial (home) route on each stack, pushed with animation off (the
    // `false` second argument) - matches Huawei's own documented pattern
    // for a Navigation that pushes its first page from aboutToAppear
    // (arkts-navigation-faq's "router、navigation动画冲突" entry). hideNavBar
    // makes the pushed page itself the visible "home" screen rather than a
    // separate NavBar underneath it.
    this.syncedNavStack.pushPath({ name: 'syncedList' }, false);
    this.meNavStack.pushPath({ name: 'meMain' }, false);
    this.devicesNavStack.pushPath({ name: 'devicesMain' }, false);
    this.syncedSplitStack.pushPath({ name: 'splitPreview' }, false);
    this.devicesSplitStack.pushPath({ name: 'splitDevice' }, false);

    const context = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window) => {
      const avoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInsetVp = px2vp(avoidArea.topRect.height);
      this.bottomInsetVp = px2vp(avoidArea.bottomRect.height);
      // The HDS title bar positions itself from the LIVE safe area
      // (avoidLayoutSafeArea), so content clearance has to follow changes
      // too (split screen, floating window, rotation) or the two disagree.
      this.mainWindow = win;
      win.on('avoidAreaChange', this.onAvoidAreaChange);
      this.windowHeightVp = px2vp(win.getWindowProperties().windowRect.height);
      this.windowWidthVp = px2vp(win.getWindowProperties().windowRect.width);
      win.on('windowSizeChange', this.onWindowSizeChange);
    }).catch(() => { /* fall back to zero insets if the query fails */ });

    void this.refreshTrustedDevices();
    void this.refreshBlockedDevices();
    void this.loadTailscaleIp();
    void this.loadSyncSettings();
    if (this.privacyAgreed) {
      this.startServices(false);
    } else {
      void this.openOnboarding();
    }
  }

  // Everything that reads the clipboard, asks for a permission or talks to
  // the network. Not before the privacy policy is agreed to (AppGallery
  // review rule 7.5): a first launch runs it from the consent step's Agree,
  // every later launch from aboutToAppear. `firstRun`: the consent step has
  // just been agreed to and the permissions step asks for notifications
  // itself, so they are not asked for here as well.
  private startServices(firstRun: boolean): void {
    if (this.servicesStarted) return;
    this.servicesStarted = true;
    const context = getContext(this) as common.UIAbilityContext;
    // Not before the privacy policy is agreed to: the clipboard's change
    // count, the device's name and its addresses. The name first, so the
    // very first beacon already carries it.
    try {
      this.watcher.restoreSeen(this.deviceSettings.getLastSeenClipCountSync(context));
      this.watcher.restoreLastWrite(parseLastWrite(this.deviceSettings.getLastWriteSync(context)));
    } catch (e) {
      // unreadable prefs - every copy counts as new
    }
    this.refreshSystemDeviceName();
    this.refreshLocalAddresses();
    // A copy while ClipLink is in front - in another app beside it, or a
    // floating window - goes out at once when auto-send is on; otherwise it
    // only lights up Paste. The watcher has already left out ClipLink's own
    // writes (a received item, a card's Copy).
    // The Paste hint lights either way: a copy that cannot be read (the app
    // beside ClipLink has focus) still has it, and a send clears it.
    this.watcher.onPasteboardChanged(() => {
      if (this.noticeOnOpen) this.pendingChange = true;
      if (this.appVisible && this.autoCapture) {
        this.captureRetried = false;
        void this.captureOnOpen();
      }
    });
    this.watcher.startListening();

    const fileStore = new FileStore(context);
    this.fileStore = fileStore;
    // Copies of files under their real names (see FileStore.namedCopy) are only
    // needed while something reads them: those from the last run go, except
    // the one a received file put on the clipboard is still pointing at.
    fileStore.clearNamedCopies(this.watcher.ownFileOnClipboard());
    const syncManager = new SyncManager(fileStore, this.trustStore, context);
    // loadSyncSettings may have run before this manager existed (a first launch).
    syncManager.setAutoApply(this.autoApply);
    // Every write of a received item to the clipboard goes through these, one
    // at a time with a capture (see SyncManager.withClipboard).
    syncManager.setClipboardHooks({
      holds: (entry: ClipboardEntry) => this.watcher.holds(contentKey(entry)),
      wrote: (entry: ClipboardEntry, prints: string[]) => { this.noteOwnClipboardWrite(prints); },
      beforeWrite: () => this.captureBeforeApply(),
    });
    syncManager.onEntryApplied((entry: ClipboardEntry, result: ApplyResult, fromPeer: boolean) => {
      netLog(`entry received: type=${entry.Type} result=${result} fromPeer=${fromPeer} visible=${this.appVisible}`);
      // An entry can be reported again - sent twice, or a file listed from
      // history before its bytes arrived - so any copy already listed goes
      // first: a repeated ForEach key breaks the list.
      const item: SyncedItem = this.syncedItemFor(entry, fromPeer);
      const listedAt: number = this.syncedItems.findIndex((i: SyncedItem) => i.id === item.id);
      const alreadyListed: boolean = listedAt !== -1;
      // Listed while its bytes were on their way (see onEntryWaiting): it is
      // only now that it has arrived.
      const listedEarly: boolean = this.listedEarly.delete(item.id);
      // Its bytes are here. A bar that was not finished by a stream (they
      // came another way, copied on this device, say) goes now; one that was
      // is fading out (see finishArrival).
      const arrival: TransferState | undefined = this.transferStateOf(item);
      if (arrival !== undefined && arrival.phase !== 'done') this.transfers.delete(this.fileHashKey(item));
      if (alreadyListed) {
        // Listed already - from a history batch, say, while its bytes were on
        // their way: it stays where it is, in its stack if it is in one.
        item.groupId = this.syncedItems[listedAt].groupId;
        item.blockId = this.syncedItems[listedAt].blockId;
        item.expected = this.syncedItems[listedAt].expected;
        const same: SyncedItem[] = this.syncedItems.slice();
        same[listedAt] = item;
        this.syncedItems = same;
      } else {
        this.showSynced([item, ...this.syncedItems].slice(0, MAX_HISTORY_ITEMS), [item.id]);
      }
      // Only what is new to the list: an entry reported a second time (see
      // above) is not news, and neither is what the clipboard holds already
      // (an older peer echoing back what this device sent), or a file that
      // came too late to go on the clipboard.
      if (fromPeer && (!alreadyListed || listedEarly) && !this.appVisible && result !== 'already' && result !== 'held') {
        void this.notifyReceivedItem(item);
      }
    });
    // A file sent from another device is listed the moment its entry is
    // checked, with a bar while its bytes arrive (see SyncManager.
    // onEntryWaiting). It used to have no card until the last byte was
    // stored, and none at all if the stream never finished.
    syncManager.onEntryWaiting((entry: ClipboardEntry) => {
      const item: SyncedItem = this.syncedItemFor(entry, true);
      const fileHash: string = this.fileHashKey(item);
      if (fileHash !== '' && !this.transfers.has(fileHash)) {
        const state: TransferState = new TransferState(this.filePayloadOf(item)?.FileSize ?? 0);
        state.update('receiving', 0, Date.now(), this.reduceMotion);
        this.transfers.set(fileHash, state);
        this.startTransferTicker();
      }
      if (this.syncedItems.some((i: SyncedItem) => i.id === item.id)) {
        this.arrivalsChanged();
        return;
      }
      this.listedEarly.add(item.id);
      this.showSynced([item, ...this.syncedItems].slice(0, MAX_HISTORY_ITEMS), [item.id]);
    });
    syncManager.onTransferProgress((update: TransferUpdate) => {
      this.transferProgress(update);
    });
    // A peer's history_batch, as one unit (see SyncManager.onBatchApplied):
    // all of its new items join the list in ONE assignment, so the cards show
    // up together and the page lays out once. When there are two or more they
    // are one stack, whose front card (the newest) goes to the top of the list,
    // the others right below it (see placeBatch).
    syncManager.onBatchApplied((batch: BatchApplied) => {
      netLog(`history batch: ${batch.added.length} new, headDone=${batch.headDone} visible=${this.appVisible}`);
      // After a head, the batch joins the group the head started (same card);
      // without one it makes its own group if it has two or more items.
      const plan: BatchPlan = this.batchGroups.batchArrived(batch.from, batch.added.length);
      const fresh: SyncedItem[] = batch.added.map((entry: ClipboardEntry) =>
        this.syncedItemFor(entry, entry.DeviceId !== this.ownDeviceId, plan.groupId, plan.blockId));
      let placed: SyncedItem[] = placeBatch(this.syncedItems, fresh, MAX_HISTORY_ITEMS);
      if (plan.settleId !== '') {
        placed = settleGroup<SyncedItem>(placed, plan.settleId, (item: SyncedItem, id: string, expected: number) => this.withGroup(item, id, expected));
      } else if (plan.groupId !== '') {
        // The stack's front card is the newest of its items, which is the
        // first of them in the list.
        const front: SyncedItem | undefined = placed.find((i: SyncedItem) => i.groupId === plan.groupId);
        if (front !== undefined) this.noteFreshStack(front.id);
      }
      this.showSynced(placed, fresh.map((i: SyncedItem) => i.id));
      const newestKey: string = entryKey(batch.newest);
      const newest: SyncedItem | undefined = fresh.find((i: SyncedItem) => i.id === newestKey);
      if (!batch.headDone && newest !== undefined && !this.appVisible && batch.applied !== 'already') {
        void this.notifyReceivedItem(newest);
      }
    });
    // The newest item of a peer's batch, ahead of the batch (see
    // SyncManager.onHeadApplied): it is listed at once, and when more are
    // coming it is already the front card of their stack, counting them.
    syncManager.onHeadApplied((head: HeadApplied) => {
      netLog(`history head: ${head.expectedNew} to come, visible=${this.appVisible}`);
      const groupId: string = this.batchGroups.headArrived(head.from, head.expectedNew, entryKey(head.newest));
      const item: SyncedItem = this.syncedItemFor(head.newest, head.newest.DeviceId !== this.ownDeviceId, groupId);
      if (groupId !== '') {
        item.expected = head.expectedNew;
        this.noteFreshStack(item.id);
      }
      this.showSynced(placeBatch(this.syncedItems, [item], MAX_HISTORY_ITEMS), [item.id]);
      if (!this.appVisible && head.applied !== 'already') void this.notifyReceivedItem(item);
    });
    // The answer to one of this device's requests (sync v2, see
    // SyncManager.onSyncApplied). The first one holds the item that went on the
    // clipboard: it is the front card of the stack of everything the sync asked
    // for, which counts all of it from the start; the answers after it join that
    // stack, right below the front card. On top of the list, whatever the
    // timestamps say (see placeBatch).
    syncManager.onSyncApplied((sync: SyncApplied) => {
      netLog(`history answer: ${sync.added.length} new, front=${sync.front !== null} last=${sync.last} superseded=${sync.superseded} quiet=${sync.quiet} visible=${this.appVisible}`);
      if (sync.quiet) {
        // The late answer to a request given up on: listed by time, in no stack.
        this.syncedItems = placeQuiet(this.syncedItems,
          sync.added.map((entry: ClipboardEntry) => this.syncedItemFor(entry, entry.DeviceId !== this.ownDeviceId)), MAX_HISTORY_ITEMS);
        return;
      }
      const frontKey: string = sync.front !== null ? entryKey(sync.front) : '';
      const plan: BatchPlan = sync.front !== null
        ? this.batchGroups.frontArrived(sync.from, sync.expectedTotal, frontKey, sync.added.length, sync.last)
        : this.batchGroups.answerArrived(sync.from, sync.added.length, sync.last);
      const fresh: SyncedItem[] = sync.added.map((entry: ClipboardEntry) =>
        this.syncedItemFor(entry, entry.DeviceId !== this.ownDeviceId, plan.groupId, plan.blockId));
      const front: SyncedItem | undefined = fresh.find((i: SyncedItem) => i.id === frontKey);
      if (front !== undefined && plan.groupId !== '' && plan.settleId === '') front.expected = sync.expectedTotal;
      let placed: SyncedItem[] = placeBatch(this.syncedItems, fresh, MAX_HISTORY_ITEMS);
      if (plan.settleId !== '') {
        placed = settleGroup<SyncedItem>(placed, plan.settleId, (item: SyncedItem, id: string, expected: number) => this.withGroup(item, id, expected));
      }
      if (plan.groupId !== '') {
        const stackFront: SyncedItem | undefined = placed.find((i: SyncedItem) => i.groupId === plan.groupId);
        if (stackFront !== undefined) this.noteFreshStack(stackFront.id);
      }
      this.showSynced(placed, fresh.map((i: SyncedItem) => i.id));
      if (front !== undefined && !sync.superseded && !this.appVisible && sync.applied !== 'already') {
        void this.notifyReceivedItem(front);
      }
    });
    // The batch a head announced came to nothing new, or its connection closed
    // before it came, or a v2 sync has nothing more to wait for: the stack
    // counts what it has.
    syncManager.onHeadSettled((from: string) => {
      const groupId: string = this.batchGroups.headSettled(from);
      if (groupId !== '') {
        this.syncedItems = settleGroup<SyncedItem>(this.syncedItems, groupId, (item: SyncedItem, id: string, expected: number) => this.withGroup(item, id, expected));
      }
    });
    // A peer deleted items: they leave the list (a stack that loses its front
    // card gets a new one, one that is left with a single item is a normal card).
    syncManager.onEntriesDeleted((keys: string[]) => {
      this.forgetItems(keys);
    });
    // The history's cap pushed items out: their cards go too, so the list
    // never shows more than the history holds (a card past it had lost its
    // file, and nothing would fetch it again).
    syncManager.onEntriesEvicted((keys: string[]) => {
      this.forgetItems(keys);
    });
    // An older item's bytes, fetched again (see SyncManager.onFileStored):
    // the list is laid out again, so its card gets the key - and the image
    // preview - it has now (see syncedItemKey).
    syncManager.onFileStored(() => {
      this.syncedItems = this.syncedItems.slice();
    });
    syncManager.onLog((message: string) => {
      this.log(message);
    });
    // Blobs an earlier run left with nothing pointing at them. Safe to run
    // alongside anything else - see FileStore.deleteUnreferenced.
    void syncManager.deleteUnreferencedFiles();
    // The connections Map lives inside SyncManager and isn't itself
    // reactive - without this the Devices tab's connected-device count
    // never updated after the first render even though the underlying
    // count was always correct (see SyncManager.ets's onConnectionsChanged).
    // Deliberately does nothing but assign the count. This callback is
    // invoked synchronously from inside SyncManager.registerConnection,
    // BEFORE conn.listen() - so anything that throws here aborts the rest
    // of registerConnection and the connection's read loop is never
    // started. That is exactly what happened when this callback also
    // rebuilt a connected-ID set: every link was registered but never
    // listened on, so no traffic flowed and the peer redialled every 2s.
    // Per-row status is derived in deviceRows() instead.
    syncManager.onUnpaired((deviceId: string) => { void this.handleUnpaired(deviceId); });
    syncManager.onConnectionsChanged((count: number) => {
      // Only links whose peer has answered count (see SyncManager.provenCount).
      this.connectedCount = syncManager.provenCount;
      this.linkChanges++;
      netLog(`connections=${count} proven=${this.connectedCount}`);
    });
    this.syncManager = syncManager;
    // Read before any connection can bring a key: one acked before it was
    // stored would never come again.
    this.bleKeys.load(context).catch((e: Error) => { netLog(`ble: keys unreadable - ${JSON.stringify(e)}`); });
    syncManager.useBleKeys(this.bleKeyExchange);
    syncManager.onPeerLink((deviceId: string, up: boolean, ble: boolean) => {
      this.bleController?.linkChanged(deviceId, up, ble);
    });
    // Removed or blocked: its BLE keys go, and the rest get a new key from here.
    this.trustStore.onUntrusted((deviceId: string) => {
      void this.bleKeyExchange.peerRemoved(deviceId, () => syncManager.bleKeySenders(deviceId));
    });
    // Shares arriving from now on; one that came before this page existed
    // (a cold start from the share panel) is drained once ownDeviceId is
    // known, below.
    context.eventHub.on(SHARED_IN_EVENT, this.onSharedIn);
    context.eventHub.on(PAIRING_ACTION_EVENT, this.onPairingAction);
    context.eventHub.on(PAIRING_LINK_EVENT, this.onPairingLinkEvent);

    this.ipLinks.announce();
    this.tcpServer.onConnection((conn: socket.TCPSocketConnection) => {
      if (this.ipLinks.bluetoothOnly) {
        this.refuseInbound(conn);
        return;
      }
      const identity = new DeviceIdentity();
      // Listening before anything is awaited: the peer's handshake is on its
      // way already (see MessageRelay in PeerConnection.ets).
      const link = new TcpSocketConnectionAdapter(conn);
      // Without capturing this, a device that only ever DIALED OUT to pair
      // (rather than being dialed) would never learn an address for
      // whoever just connected to it - meaning it could never later
      // reconnect off-LAN on its own (see reconnectOffLanPeers), only ever
      // be reconnected TO. getRemoteAddress() is what makes reconnect work
      // in both directions regardless of who initiated the original pairing.
      conn.getRemoteAddress()
        .then((addr: socket.NetAddress) => addr.address)
        .catch(() => null)
        .then((remoteAddress: string | null) => {
          // A stranger is let in only while this device is visible to it
          // (identity/Discoverability.ets); a hidden one drops it silently.
          PeerConnection.create(link, identity, this.trustStore, context, this.blockCheck(), this.passphraseKeyStore, this.ownDeviceName(),
            undefined, () => this.strangers.isVisible())
            .then((peerConn: PeerConnection | null) => {
              if (peerConn === null) {
                netLog(`accepted connection from ${remoteAddress ?? 'unknown'}: no usable handshake`);
                conn.close().catch(() => { /* already closed - fine */ });
                return;
              }
              this.handleNewConnection(peerConn, remoteAddress, true);
            });
        });
    });
    // A failed bind is tried again until it works (see TcpServer.start);
    // each failure is logged, so a port held by something else shows up.
    this.tcpServer.onError((e: BusinessError, retryInMs: number) => {
      netLog(`TCP server: listen on ${TCP_PORT} failed (${e.code} ${e.message}) - retrying in ${retryInMs / 1000} s`);
      this.log(`TCP server error: ${e.message} - retrying`);
    });
    this.tcpServer.start(TCP_PORT).catch((e: BusinessError) => {
      this.log(`TCP server error: ${e.message}`);
    });

    this.discovery.onError((context: string, e: BusinessError) => {
      netLog(`discovery ${context} failed: ${e.code} ${e.message}`);
    });
    this.discovery.onPeerDiscovered((beacon: PeerBeacon) => {
      // This device's own broadcast loops back: nothing here is for it (the
      // device list leaves it out, and it is never trusted or dialled).
      if (beacon.deviceId === this.ownDeviceId) return;
      const existingIndex = this.receivedBeacons.findIndex(b => b.deviceId === beacon.deviceId);
      if (existingIndex === -1) {
        // Once per device per run: whether a device's beacons reach this one
        // at all was invisible, and broadcast can work one way only.
        netLog(`beacon: first from ${deviceFingerprint(beacon.deviceId)} at ${beacon.senderIp}`);
        this.receivedBeacons = [beacon, ...this.receivedBeacons].slice(0, 30);
      } else {
        // A known name is never forgotten over a beacon that lacks one.
        const known: PeerBeacon = this.receivedBeacons[existingIndex];
        if (beacon.name === null) beacon.name = known.name;
        // Each device beacons every 2 s, nearly always the same: the state is
        // only replaced when something in it changed, or every beacon re-ran
        // the device list's build for each card that reads it. Nothing reads
        // how fresh a beacon is.
        if (!sameBeacon(known, beacon)) {
          const updated = this.receivedBeacons.slice();
          updated[existingIndex] = beacon;
          this.receivedBeacons = updated;
        }
      }
      // The beacon's name stays here, in memory: beacons are unsigned, so
      // it's never written to the trust store (see TrustedDevice.name).
      void this.maybeAutoTrustViaPassphrase(beacon);
      void this.maybeAutoConnect(beacon);
    });

    const identity = new DeviceIdentity();
    identity.getPublicKeyBase64().then((id: string) => {
      this.ownDeviceId = id;
      netLog(`ownDeviceId=${id}`);
      this.refreshPairingPayload();
      void this.loadHistoryIntoList();
      void this.drainPendingShares();
      // A pairing link the app was opened with (a cold start from a scan).
      void this.drainPairingLink();
      // Same helper the foreground restart uses, and a bind failure is
      // retried rather than swallowed - it means no peer is ever
      // discovered, which previously looked like "sync just doesn't work"
      // with nothing in the log to say why.
      this.startDiscoveryOrRetry();
      void this.refreshPassphraseState();
      // The key and the engine are ready: what was copied before the app
      // opened can go now (see captureOnOpen).
      void this.captureOnOpen();
      // Must run AFTER ownDeviceId is actually set, not just after this
      // .then() is scheduled - reconnectOffLanPeers's tie-breaker compares
      // against this.ownDeviceId, and calling it any earlier (e.g. from
      // aboutToAppear's own body, outside this callback) raced this
      // assignment: it ran with ownDeviceId still '' (empty string, before
      // the async key lookup resolved), so EVERY peer's key compared as
      // ">= ours" against the empty string and got skipped - a false
      // "let them reconnect to us instead" reading, not a real decision.
      // That's what made a cold start silently miss its immediate
      // reconnect attempt and sit waiting for the next 30s interval tick
      // instead, even though this call was already here.
      void this.reconnectOffLanPeers();
      void this.startBle();
    });

    if (!firstRun) void this.ensureNotificationPermission();
    // setInterval doesn't fire immediately - the explicit call above (now
    // correctly sequenced after ownDeviceId is set) is what actually makes
    // a just-reopened app try reconnecting right away instead of sitting
    // disconnected from any off-LAN (e.g. Tailscale) peer for up to 30s.
    this.offLanReconnectTimerId = setInterval(() => { void this.reconnectOffLanPeers(); }, 30000);
  }

  // ArkUI page-visibility hook - fires whenever this page becomes visible
  // again, including resuming the app from the background (aboutToAppear
  // does NOT re-run for that; it only runs once when the page is first
  // built, e.g. a genuine cold start). A backgrounded app can easily have
  // had its TCP connections quietly die (mobile OSes are aggressive about
  // suspending background network activity), so foregrounding is exactly
  // the other moment - besides a cold start - that deserves an immediate
  // reconnect attempt instead of waiting on the 30s interval. ownDeviceId
  // is already populated by now (it was set back when the page first
  // appeared), so unlike the cold-start call in aboutToAppear, there's no
  // ordering race to worry about here.
  //
  // reconnectOffLanPeers alone only re-dials trusted peers with a cached
  // off-LAN (e.g. Tailscale) address - it has no path for a same-LAN peer
  // at all. A same-LAN reconnect is entirely beacon-driven: it only
  // happens when discovery's own UDP socket delivers a fresh 'message'
  // event to maybeAutoConnect. If the OS suspended or invalidated that
  // socket while the app was backgrounded (this app requests no
  // continuousTask grant, so it has no protection from that), it can sit
  // silently dead, which is why a same-LAN peer could take "seemingly
  // forever" to reconnect after foregrounding.
  //
  // The restart MUST be sequenced, not fire-and-forget. An earlier version
  // called stop() (which did not await its socket close) and then start()
  // on the next line; the new bind hit the still-open fixed port, threw
  // EADDRINUSE, and because the call was `void`-ed nothing retried - so
  // discovery died on the FIRST foreground and stayed dead, taking
  // clipboard sync with it. stop() now awaits the close, this awaits
  // stop(), and a failed bind is retried once rather than swallowed.
  onPageShow(): void {
    this.strangers.change(() => { this.appVisible = true; });
    // The permission can have been given or taken away in Settings meanwhile.
    if (this.privacyAgreed) this.refreshBleGate();
    this.bleGate.setVisible(true);
    // Back in view with a request waiting that only got a notification: the
    // dialog takes over, and the notification goes.
    this.cancelPairingNotification();
    this.clearReceivedNotification();
    if (this.pendingPairingConn !== null && !this.pairingDialogShown) this.presentPairingDialog();
    // Nothing below before the privacy policy is agreed to (see startServices).
    if (!this.privacyAgreed) return;
    void this.restartDiscovery();
    void this.reconnectOffLanPeers();
    this.refreshLocalAddresses();
    // The phone may have been renamed in Settings while ClipLink was in the
    // background - with no override set, that's the name to go by now.
    this.refreshSystemDeviceName();
    // The permission can have been given or taken away in Settings meanwhile.
    this.autoCapture = this.autoCaptureWanted && isPasteboardReadGranted();
    // A moment for the window to take focus: the system lets only the app in
    // front read the clipboard.
    this.captureRetried = false;
    setTimeout(() => { void this.captureOnOpen(); }, 300);
    // HarmonyOS's closest equivalent of Android's "send my clipboard when I
    // open ClipLink": reading the clipboard needs READ_PASTEBOARD (an ACL-only
    // restricted permission) or a PasteButton tap, so the app can't send it
    // on its own - but getChangeCount needs no permission, so it can at
    // least point at the Paste button when something new was copied while
    // ClipLink was in the background ('update' callbacks can't run then).
    if (this.noticeOnOpen && this.watcher.hasUnseenChange()) {
      this.pendingChange = true;
    }
  }

  // Out of view: a request that is still waiting is now for nobody to see,
  // so say so with a notification.
  onPageHide(): void {
    this.strangers.change(() => { this.appVisible = false; });
    this.bleGate.setVisible(false);
    if (this.pendingPairingConn !== null) void this.postPairingNotification();
  }

  private async restartDiscovery(): Promise<void> {
    if (this.ownDeviceId.length === 0) return;
    // A cold start has just brought discovery up (aboutToAppear), and the
    // first onPageShow comes right after: no need to tear down a socket bound
    // moments ago - just say we are here again.
    if (Date.now() - this.discoveryUpAtMs < FRESH_DISCOVERY_MS) {
      this.discovery.beaconNow();
      return;
    }
    await this.discovery.stop();
    this.startDiscoveryOrRetry();
  }

  // Starts discovery, and if that fails (the port still held by the copy
  // of this app just killed, say) tries again 1 s, 2 s, 4 s ... 30 s later
  // until it works. A cold start used to try once and log: with no beacon
  // going out, no device that dials this one ever heard it, and nothing
  // dialled from here, until the user happened to leave and come back.
  // Only one chain of tries at a time: a new start cancels a waiting retry.
  private startDiscoveryOrRetry(pauseMs: number = DISCOVERY_RETRY_MIN_MS): void {
    if (this.discoveryRetryTimerId !== -1) {
      clearTimeout(this.discoveryRetryTimerId);
      this.discoveryRetryTimerId = -1;
    }
    this.startDiscovery().catch((e: BusinessError) => {
      netLog(`discovery: start failed (${e.code} ${e.message}) - retrying in ${pauseMs / 1000} s`);
      this.log(`discovery failed to start (${e.message}) - retrying`);
      this.discoveryRetryTimerId = setTimeout(() => {
        this.discoveryRetryTimerId = -1;
        this.startDiscoveryOrRetry(Math.min(pauseMs * 2, DISCOVERY_RETRY_MAX_MS));
      }, pauseMs);
    });
  }

  // Single definition of how discovery is started, so the cold-start path
  // and the foreground-restart path cannot drift apart.
  private async startDiscovery(): Promise<void> {
    await this.discovery.start(
      this.ownDeviceId,
      TCP_PORT,
      () => this.cachedProof,
      () => this.tailscaleIp.length > 0 ? this.tailscaleIp : null,
      () => this.ownDeviceName(),
      this.strangers.beaconGates(),
    );
    this.discoveryUpAtMs = Date.now();
  }

  // The name this device sends in beacons, handshakes and its pairing code:
  // the Me screen's override if set, else the system's. Read fresh each
  // time, so a rename reaches the next beacon/handshake without a restart.
  private ownDeviceName(): string | null {
    return effectiveDeviceName(this.deviceNameOverride, this.systemDeviceName);
  }

  // Re-read on every return to the foreground (onPageShow), not just once:
  // aboutToAppear runs only on a cold start. Beacons and handshakes read
  // ownDeviceName() fresh; the pairing code is rebuilt here.
  private refreshSystemDeviceName(): void {
    const name: string = getLocalDeviceName(getContext(this) as common.UIAbilityContext);
    if (name === this.systemDeviceName) return;
    this.systemDeviceName = name;
    if (this.ownDeviceId.length > 0) this.refreshPairingPayload();
  }

  // From the installed package itself, so a version bump in app.json5 can't
  // leave the Me page's line stale. If the lookup fails the line stays hidden.
  private readAppVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.appVersionName = info.versionName;
    } catch (e) {
      // keep the empty defaults
    }
  }

  aboutToDisappear(): void {
    this.stopTransferTicker();
    this.deviceFilter.dispose();
    this.pairingSlot?.dispose();
    this.pairingBarStack?.dispose();
    try {
      accessibility.offAnimationReduceStateChange(this.onAnimationReduce);
    } catch (e) {
      // never subscribed
    }
    this.mainWindow?.off('avoidAreaChange', this.onAvoidAreaChange);
    this.mainWindow?.off('windowSizeChange', this.onWindowSizeChange);
    (getContext(this) as common.UIAbilityContext).eventHub.off(SHARED_IN_EVENT, this.onSharedIn);
    (getContext(this) as common.UIAbilityContext).eventHub.off(PAIRING_ACTION_EVENT, this.onPairingAction);
    (getContext(this) as common.UIAbilityContext).eventHub.off(PAIRING_LINK_EVENT, this.onPairingLinkEvent);
    this.watcher.stopListening();
    if (this.discoveryRetryTimerId !== -1) {
      clearTimeout(this.discoveryRetryTimerId);
      this.discoveryRetryTimerId = -1;
    }
    void this.discovery.stop();
    this.tcpServer.stop();
    this.bleController?.stop();
    if (this.offLanReconnectTimerId !== -1) {
      clearInterval(this.offLanReconnectTimerId);
      this.offLanReconnectTimerId = -1;
    }
  }

  // System/gesture back button for the item-detail view and Me sub-screens
  // used to be handled here, since both were plain @State-driven overlays
  // with no real back-stack concept. Now that both are real NavDestinations
  // (see syncedPageMap/mePageMap), each one's own .onBackPressed() handler
  // intercepts system back before it would ever reach this page-level
  // hook - closeItemDetail/setMeScreen('main') are called from there
  // instead, via the same animateTo-wrapped pop this uses for the visible
  // back buttons. Nothing left here needs handling; false lets the
  // system's default (exit) behavior proceed once at a top-level tab.
  onBackPress(): boolean {
    return false;
  }

  // Every navigation into/out of the Me tab's sub-screens goes through this,
  // not a plain field assignment: it also drives the real push/pop on
  // meNavStack, since immersive material requires the back button to live in
  // an actual NavDestination title bar (see mePageMap). This single call site
  // keeps meScreen and the nav stack in sync whether a sub-screen is entered
  // via settingsRow's onTap or left via its title bar back button or a system
  // back gesture (onBackPressed). animated only matters when going back to
  // 'main': false when Me is not on screen (see returnTabToMain).
  private setMeScreen(screen: MeScreen, animated: boolean = true): void {
    const previous: MeScreen = this.meScreen;
    this.meScreen = screen;
    if (previous === 'autoconnect' && screen !== 'autoconnect') this.endPasscodeEdit();
    if (screen === 'main' && previous !== 'main') {
      this.meNavStack.pop(animated);
    } else if (screen !== 'main' && previous === 'main') {
      this.meNavStack.pushPath({ name: screen }, true);
    } else if (screen !== 'main' && screen !== previous) {
      this.meNavStack.replacePath({ name: screen }, false);
    }
  }

  // ---- Discoverability (identity/Discoverability.ets) ----

  @State discoverability: Discoverability = DEFAULT_DISCOVERABILITY;
  // The waiting request came in through the TCP server rather than a dial
  // the user made, so hiding this device withdraws it.
  private pendingPairingInbound: boolean = false;

  // Reads the page's own state fresh each time (networking/StrangerVisibility.ets).
  private strangers: StrangerVisibility = new StrangerVisibility(
    {
      mode: (): Discoverability => this.discoverability,
      pairingScreenOpen: (): boolean => this.pairingOpen,
      inForeground: (): boolean => this.appVisible,
    },
    {
      trusted: (): TrustedDevice[] => this.trustedDevices,
      heard: (): PeerBeacon[] => this.receivedBeacons,
      isBlocked: (deviceId: string): boolean => this.isBlockedNow(deviceId),
    },
    {
      announce: (): void => { this.discovery.beaconNow(); },
      withdrawStrangerRequest: (): void => { this.withdrawStrangerRequest(); },
      applyMode: (mode: Discoverability): void => {
        this.discoverability = mode;
        this.discoverabilityBar.mode = mode;
      },
      storeMode: (mode: Discoverability): Promise<void> =>
        this.deviceSettings.setDiscoverability(getContext(this) as common.UIAbilityContext, mode),
    });

  // Closed through clearPendingPairing, the way an expired request goes, so
  // its dialog and notification go with it. Only one that came in: a dial the
  // user made stays theirs.
  private withdrawStrangerRequest(): void {
    const pending: PeerConnection | null = this.pendingPairingConn;
    if (pending === null || !this.pendingPairingInbound) return;
    netLog(`pairing request from ${deviceFingerprint(pending.peerDeviceId)} withdrawn: this device is hidden now`);
    pending.close();
    this.clearPendingPairing();
  }

  // ---- Pair a device: pushed on the Devices tab's own stack ----

  // Pair a device is open (on whichever Devices stack holds it). The + button
  // hides while it is.
  @State pairingOpen: boolean = false;
  // Which view the pairing page shows (ui/pairing/PairingSwitch.ets).
  @State pairingView: number = PAIRING_NEARBY;
  // What the switch in the pairing title bar follows; see TitleBarSlot for why
  // the slot is a plain field.
  private pairingSwitch: PairingSwitchParams = new PairingSwitchParams();
  private pairingSlot: TitleBarSlot<PairingSwitchParams> | null = null;
  // The Discoverability select at the bar's right end, and what it follows
  // (ui/pairing/DiscoverabilityBarSelect.ets).
  private pairingBarStack: TitleBarStack<DiscoverabilityBarParams> | null = null;
  private discoverabilityBar: DiscoverabilityBarParams = new DiscoverabilityBarParams();
  // The layout pairing was pushed in: one column on devicesNavStack, the split
  // on devicesSplitStack (its right pane).
  private pairingInSplit: boolean = false;

  private pairingStack(): NavPathStack {
    return this.pairingInSplit ? this.devicesSplitStack : this.devicesNavStack;
  }

  // From the Devices + button, a pairing link or anything else that wants to
  // pair: shows the Devices tab with Pair a device on top.
  private openPairing(): void {
    // The user is here to pair: no device stays held back.
    this.requestQuiet.clear();
    if (this.currentTabIndex !== DEVICES_TAB) this.currentTabIndex = DEVICES_TAB;
    if (this.pairingOpen) return;
    if (this.deviceDetailShown()) this.dropDeviceDetail();
    this.pairingInSplit = this.isSplitLayout();
    this.strangers.change(() => { this.pairingOpen = true; });
    this.pairingStack().pushPath({ name: 'pairing' }, true);
  }

  // Back to the device list, popping Auto connect too if it sits over pairing.
  private closePairing(animated: boolean = true): void {
    if (!this.pairingOpen) return;
    this.strangers.change(() => { this.pairingOpen = false; });
    this.endPasscodeEdit();
    const stack: NavPathStack = this.pairingStack();
    const at: number = stack.getAllPathName().indexOf('pairing');
    if (at > 0) stack.popToIndex(at - 1, animated);
  }

  // The pairing page's Auto connect button: the same page as Me's row, over
  // pairing, so back returns there.
  private openAutoConnectFromPairing(): void {
    if (!this.pairingOpen) return;
    this.pairingStack().pushPath({ name: 'autoconnect' }, true);
  }

  private closeAutoConnectOverPairing(): void {
    this.endPasscodeEdit();
    const stack: NavPathStack = this.pairingStack();
    const names: string[] = stack.getAllPathName();
    if (names.length > 0 && names[names.length - 1] === 'autoconnect') stack.pop(true);
  }

  // The window crossed the split width with pairing open: move it to the
  // stack the new layout shows, without animation.
  private followPairingLayout(): void {
    if (!this.pairingOpen || this.pairingInSplit === this.isSplitLayout()) return;
    const old: NavPathStack = this.pairingStack();
    const names: string[] = old.getAllPathName();
    const at: number = names.indexOf('pairing');
    if (at > 0) old.popToIndex(at - 1, false);
    this.pairingInSplit = this.isSplitLayout();
    for (const name of names.slice(Math.max(at, 0))) {
      this.pairingStack().pushPath({ name: name }, false);
    }
  }

  // The pairing switch lives in a title-bar slot and cannot read accent().
  onAccentThemeChanged(): void {
    this.pairingSwitch.accent = this.accent();
    this.discoverabilityBar.accent = this.accent();
    this.discoverabilityBar.tint = this.accentTint();
  }

  private pickPairingView(index: number): void {
    this.pairingSwitch.index = index;
    this.pairingView = index;
  }

  // The tab shown before the last switch. Not currentTabIndex: when the switch
  // is made in code (openPairing) that already holds the new tab by the time
  // Tabs reports the change.
  private lastShownTab: number = 0;

  // Each tab keeps its own navigation stack, so a tab left on a sub-screen (an
  // item preview, a device's detail or pairing, a Me screen) came back showing
  // that sub-screen instead of the tab the user tapped. Two callers: the tab
  // that was just left, once it is off screen (nobody is watching, so no
  // animation), and the tab that is being tapped while it is already showing
  // (on screen, so the same animated pop the back button makes). Either way it
  // goes back to its main screen.
  private returnTabToMain(tab: number, onScreen: boolean = false): void {
    if (tab === SYNCED_TAB) {
      if (this.syncedNavStack.size() > 1) {
        if (onScreen) this.closeItemDetail(); else this.dropItemDetail();
      }
    } else if (tab === DEVICES_TAB) {
      if (this.pairingOpen) {
        this.closePairing(onScreen);
      } else if (this.deviceDetailShown()) {
        if (onScreen) this.closeDeviceDetail(); else this.dropDeviceDetail();
      }
    } else if (this.meScreen !== 'main') {
      this.setMeScreen('main', onScreen);
    }
  }

  // Text built in code (toasts, dialog bodies, status lines) - see
  // i18n/Strings.ets. Resolved when called, in the language then in effect.
  private str(res: Resource, ...args: Array<string | number>): string {
    void this.language;
    return resText(getContext(this), res, ...args);
  }

  // A plural resource for a count - "1 device" / "3 devices".
  private countStr(res: Resource, count: number): string {
    void this.language;
    return resCount(getContext(this), res, count);
  }

  // "a or b or c" - the "or" is the language's. Only ever shown to the user.
  private joinAddresses(addresses: string[]): string {
    if (addresses.length === 0) return '';
    let joined: string = addresses[0];
    for (let i = 1; i < addresses.length; i++) {
      joined = this.str($r('app.string.address_or'), joined, addresses[i]);
    }
    return joined;
  }

  private async refreshTrustedDevices(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.trustedDevices = await this.trustStore.getAllTrustedDevices(context);
  }

  private async refreshBlockedDevices(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.blockedDevices = await this.blockStore.getAll(context);
  }

  // The handshake's question about a claimed key, answered from the store.
  private blockCheck(): (deviceId: string) => Promise<boolean> {
    const context = getContext(this) as common.UIAbilityContext;
    return (deviceId: string): Promise<boolean> => this.blockStore.isBlocked(context, deviceId);
  }

  // Synchronous, from the mirrored list: for the beacon paths, which run
  // every two seconds per peer.
  // Trusted and not blocked, as of now.
  private async isTrustedNow(deviceId: string): Promise<boolean> {
    const context = getContext(this) as common.UIAbilityContext;
    return !this.isBlockedNow(deviceId) && (await this.trustStore.isTrusted(context, deviceId));
  }

  private isBlockedNow(deviceId: string): boolean {
    return this.blockedDevices.some((d: BlockedDevice) => sameIdentityKey(d.deviceId, deviceId));
  }

  // Keeps a trusted device's stored name current from its handshake, so the
  // Devices list still names it once it's off the LAN - but only once this
  // connection's first envelope has decrypted (see
  // PeerConnection.onSessionProven): the handshake's signature doesn't
  // cover the name, so a replayed handshake could claim any. Every trusted
  // connection goes through here, freshly paired or passcode-trusted ones
  // included - their trust records are written without a name. Never given
  // a beacon's name - anyone on the LAN can send one.
  private rememberNameOnceProven(conn: PeerConnection): void {
    const name: string | null = conn.peerName;
    if (name === null) return;
    conn.onSessionProven(() => { void this.maybeRememberPeerName(conn.peerDeviceId, name); });
  }

  // Checked against the in-memory list first, so an unchanged name writes
  // nothing. A device missing from that list still reaches rememberName,
  // which only ever updates an existing record: a passcode auto-trust's
  // record can be stored before the list is re-read.
  private async maybeRememberPeerName(deviceId: string, name: string): Promise<void> {
    const known: TrustedDevice | undefined = this.trustedDevices.find((d: TrustedDevice) => d.publicKey === deviceId);
    if (known !== undefined && known.name === name) return;
    const context = getContext(this) as common.UIAbilityContext;
    if (await this.trustStore.rememberName(context, deviceId, name)) {
      await this.refreshTrustedDevices();
    }
  }

  // A peer's name for prompts and toasts: the one just received if given,
  // else its trust record's, else its beacon's (unsigned, so only while
  // nothing better is known - same rule as deviceRows), else its short id.
  private peerLabel(deviceId: string, name: string | null = null): string {
    return this.peerName(deviceId, name) ?? shortDeviceId(deviceId);
  }

  private peerName(deviceId: string, name: string | null): string | null {
    if (name !== null && name.length > 0) return name;
    const known: TrustedDevice | undefined = this.trustedDevices.find((d: TrustedDevice) => d.publicKey === deviceId);
    if (known !== undefined && known.name !== undefined && known.name.length > 0) return known.name;
    const beacon: PeerBeacon | undefined = this.receivedBeacons.find((b: PeerBeacon) => b.deviceId === deviceId);
    if (beacon !== undefined && beacon.name !== null) return beacon.name;
    return null;
  }

  // A pairing request's title: "Pair with {name}?". The name is whatever the
  // other device chose to call itself, so it could claim to be one of yours;
  // its fingerprint (what its own Me screen shows) sits on a line of its own
  // in the body, which a name can't fake (a sanitised name holds no line
  // breaks - see normalizeDeviceName).
  private pairingRequestTitle(deviceId: string, name: string | null): string {
    const claimed: string | null = this.peerName(deviceId, name);
    return claimed !== null
      ? this.str($r('app.string.pairing_request_title_named'), claimed)
      : this.str($r('app.string.pairing_request_title_unnamed'));
  }

  // A pairing request's body: the warning line, then the fingerprint line.
  private pairingRequestMessage(deviceId: string): string {
    return `${this.str($r('app.string.pairing_request_warning'))}\n${this.str($r('app.string.pairing_request_fingerprint_line'), deviceFingerprint(deviceId))}`;
  }

  // The actual "foreground lifecycle" requirement: connect automatically
  // to any already-trusted device as soon as its beacon is heard, no user
  // action needed. Tie-breaker matches Discovery.cs's Windows logic
  // (only the smaller-public-key side initiates) so both devices don't
  // simultaneously dial each other.
  private async maybeAutoConnect(beacon: PeerBeacon): Promise<void> {
    if (beacon.deviceId === this.ownDeviceId) return;
    if (this.isBlockedNow(beacon.deviceId)) return;
    if (this.syncManager?.hasIpLink(beacon.deviceId)) {
      this.dialFallback.connected(beacon.deviceId);
      return;
    }
    if (this.connectingTo.has(beacon.deviceId)) return;

    // Reserved synchronously, before the first await below - the
    // has()-check-then-add() pair has to stay atomic from this point on, or
    // two beacon packets for the same peer arriving close together (e.g. a
    // burst flushed at once on resume from backgrounding) can both pass the
    // has() check above (neither has added yet) while the first call is
    // still awaiting trustStore.isTrusted(), and both end up dialing - a
    // genuine duplicate connection to the same peer. See
    // SyncManager.ets's registerConnection for what that duplicate then
    // causes (split-brain between the two ends).
    this.connectingTo.add(beacon.deviceId);
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const isTrusted = await this.trustStore.isTrusted(context, beacon.deviceId);
      if (!isTrusted) return;
      // The other device should dial (its key sorts after ours); if it has not after a
      // while it does not trust this one, and the dial from here is what asks it (see
      // DialFallback).
      if (beacon.deviceId >= this.ownDeviceId && !this.dialFallback.due(beacon.deviceId)) return;
      await this.connectToBeacon(beacon);
    } finally {
      this.connectingTo.delete(beacon.deviceId);
    }
  }

  // Single funnel for every freshly-created PeerConnection, whichever of
  // the three places created it (incoming TCP, LAN beacon dial, or manual
  // Pair by Address) - an already-trusted peer is registered immediately
  // like today; a stranger's request (see PeerConnection.create) gets an
  // explicit local accept/reject prompt instead, never auto-registered.
  // inbound: it came in through the TCP server, not from a dial made here.
  private handleNewConnection(peerConn: PeerConnection, address: string | null, inbound: boolean = false): void {
    netLog(`handleNewConnection: peer=${deviceFingerprint(peerConn.peerDeviceId)} address=${address ?? 'null'} wasAlreadyTrusted=${peerConn.wasAlreadyTrusted} newlyTrustedViaPassphrase=${peerConn.newlyTrustedViaPassphrase}`);
    if (this.isBlockedNow(peerConn.peerDeviceId)) {
      // Blocked after the handshake began and before it got here: refused,
      // however it got this far.
      peerConn.close();
      return;
    }
    if (peerConn.wasAlreadyTrusted) {
      // Registered FIRST, before any trust-store write or activity-log
      // append. Those are conveniences; starting the connection's read
      // loop is not. Doing them first meant that if any of them threw,
      // registerConnection was skipped entirely - the link stayed
      // unregistered and unlistened, isConnected() stayed false, and the
      // peer redialled every 2s forever while no clipboard data moved.
      if (address !== null) this.connectionAddresses.set(peerConn.peerDeviceId, address);
      this.syncManager?.registerConnection(peerConn);
      // Its handshake's name waits for the first envelope - see
      // rememberNameOnceProven. The trust() calls below never carry it.
      this.rememberNameOnceProven(peerConn);
      if (peerConn.newlyTrustedViaPassphrase) {
        // The handshake itself carried a matching passphrase proof - same
        // auto-trust the LAN beacon already does passively, just over a
        // direct connection instead (works off-LAN, e.g. via Pair by
        // Address over Tailscale). Persist it so future reconnects don't
        // need the passphrase proof again.
        const context = getContext(this) as common.UIAbilityContext;
        void this.trustStore.trust(context, peerConn.peerDeviceId, address ?? undefined).then(() => { void this.refreshTrustedDevices(); });
        this.log(`auto-paired via passcode: ${shortDeviceId(peerConn.peerDeviceId)}`);
      } else {
        if (address !== null) {
          // Already trusted, but now we know a real address for this peer
          // (e.g. captured off an incoming connection whose remote endpoint
          // we just read, or a fresh dial) - back-fill it. trust() upserts
          // the address on an existing entry (see TrustStore.ets), so this
          // is what actually fixes a trust record that was written back
          // when the accept loop didn't capture an address at all (an old
          // bug - it always passed null), instead of leaving it permanently
          // stuck with no address to reconnect off-LAN with.
          const context = getContext(this) as common.UIAbilityContext;
          // Only ever an update: a device removed while this handshake was
          // under way is not trusted again by it (trust() would write its
          // record back), and its connection goes.
          void this.trustStore.updateAddress(context, peerConn.peerDeviceId, address).then((stillTrusted: boolean) => {
            if (!stillTrusted) {
              this.syncManager?.disconnect(peerConn.peerDeviceId);
              return;
            }
            void this.refreshTrustedDevices();
          });
        }
        this.log(`connected: ${shortDeviceId(peerConn.peerDeviceId)}`);
      }
      return;
    }
    if (inbound && !this.strangers.isVisible()) {
      // Hidden while its handshake ran: dropped without a word, as
      // PeerConnection.create drops one that arrives hidden.
      peerConn.close();
      return;
    }
    const quiet: QuietState = this.requestQuiet.state(peerConn.peerDeviceId);
    if (quiet !== 'none') {
      // Ignored, or removed, a little while ago: no new prompt for it (see
      // RequestQuiet). One that was removed is told so again - it may not have
      // heard the first time.
      this.log(`a pairing request from ${shortDeviceId(peerConn.peerDeviceId)} was held back - it was ignored or removed a while ago`);
      if (quiet === 'removed') {
        // Told once: after that a request from it - the user trusting this device from
        // there - is a real one.
        this.requestQuiet.release(peerConn.peerDeviceId);
      }
      this.closeAndTell(peerConn, quiet === 'removed');
      return;
    }
    if (this.pendingPairingConn !== null) {
      // Already asking about a different candidate - don't juggle two at
      // once; whichever arrived second just doesn't get to pair this round
      // (it can ask again).
      peerConn.close();
      return;
    }
    if (peerConn.isClosed) return; // gone before it was asked about
    this.pendingPairingConn = peerConn;
    // A dialler that hangs up takes its request with it: no dialog or
    // notification left for a connection that no longer exists (a device
    // that dialled here by mistake, say, and dropped the answer).
    peerConn.onClosed(() => { this.dropClosedRequest(peerConn); });
    this.pendingPairingInbound = inbound;
    this.pendingPairingPeerId = peerConn.peerDeviceId;
    this.pendingPairingAddress = address ?? '';
    this.pendingPairingName = peerConn.peerName;
    this.pairingDialogShown = false;
    // Ignored if nobody answers: see PAIRING_REQUEST_TTL_MS.
    this.pairingExpiryTimerId = setTimeout(() => { this.expirePairingRequest(peerConn); }, PAIRING_REQUEST_TTL_MS);
    // In view: a dialog over whatever page is open (ui/pairing/PairingRequestDialog.ets,
    // not a page of its own). Out of view: a notification with Trust and
    // Ignore - and the dialog follows when the app comes back (onPageShow).
    if (this.appVisible) {
      this.presentPairingDialog();
    } else {
      void this.postPairingNotification();
    }
  }

  // The waiting request as a dialog over whatever is open. Trust or Ignore,
  // and only those: Ignore closes this one request and remembers nothing, so
  // the device can ask again - blocking it is a deliberate act on the Devices
  // tab. Each button names the request it was put up for, so a dialog that
  // outlived its request (it expired) cannot answer whoever asked next.
  private presentPairingDialog(): void {
    const conn = this.pendingPairingConn;
    if (conn === null) return;
    const requester: string = conn.peerDeviceId;
    this.pairingDialogShown = true;
    this.pairingDialog = new CustomDialogController({
      builder: PairingRequestDialog({
        title: this.pairingRequestTitle(requester, conn.peerName),
        message: this.pairingRequestMessage(requester),
        onTrust: () => { void this.acceptPairing(requester); },
        onIgnore: () => { this.rejectPairing(requester); },
      }),
      cancel: () => { this.rejectPairing(requester); },
    });
    this.pairingDialog.open();
  }

  // The waiting request's connection closed: the request goes with it.
  private dropClosedRequest(conn: PeerConnection): void {
    if (this.pendingPairingConn !== conn) return; // answered since
    netLog(`pairing request from ${deviceFingerprint(conn.peerDeviceId)} withdrawn: its connection closed`);
    this.clearPendingPairing();
  }

  // Ignores a request nobody answered in time - if it is still the one waiting.
  private expirePairingRequest(conn: PeerConnection): void {
    if (this.pendingPairingConn !== conn) return; // answered since
    this.log('a pairing request went unanswered and was ignored');
    this.rejectPairing(conn.peerDeviceId, true);
  }

  // Everything that belongs to the waiting request, gone together: the
  // timer, the dialog flag and the notification.
  private clearPendingPairing(): void {
    if (this.pairingExpiryTimerId !== -1) {
      clearTimeout(this.pairingExpiryTimerId);
      this.pairingExpiryTimerId = -1;
    }
    this.pendingPairingConn = null;
    this.pendingPairingInbound = false;
    this.pendingPairingPeerId = '';
    this.pendingPairingAddress = '';
    this.pendingPairingName = null;
    this.pairingDialogShown = false;
    // Gone with its request, whatever ended it: answered, expired or withdrawn.
    this.pairingDialog?.close();
    this.pairingDialog = null;
    this.cancelPairingNotification();
  }

  // Trust: the answer to the dialog's (and the notification's) Trust.
  // expecting is the id the answer was given FOR: nothing happens if the
  // request waiting now is a different one.
  async acceptPairing(expecting?: string): Promise<void> {
    const conn = this.pendingPairingConn;
    if (conn === null) {
      // Answered, expired or withdrawn while the dialog was up.
      promptAction.showToast({ message: $r('app.string.toast_pairing_cancelled') });
      return;
    }
    if (expecting !== undefined && !sameIdentityKey(conn.peerDeviceId, expecting)) return;
    if (conn.isClosed) {
      // The other side rejected or gave up while this prompt was up.
      // Trusting it anyway would pair this side only.
      this.clearPendingPairing();
      promptAction.showToast({ message: $r('app.string.toast_pairing_cancelled') });
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const address = this.pendingPairingAddress.length > 0 ? this.pendingPairingAddress : undefined;
    // Without the name the prompt showed - it's stored once this
    // connection's first envelope decrypts (see rememberNameOnceProven).
    await this.trustStore.trust(context, conn.peerDeviceId, address);
    await this.refreshTrustedDevices();
    // Expired or answered while the record was being written: the trust is
    // kept, and the connection is already closed.
    if (this.pendingPairingConn !== conn || conn.isClosed) return;
    this.clearPendingPairing();
    if (conn.overflowed) {
      // It sent more while it waited than a request may hold, and that was
      // dropped (see PeerConnection.overflowed): trusted, but this link is
      // missing lines. Closed, so the next beacon or redial brings up a clean
      // one that syncs everything.
      conn.close();
      this.log(`paired: ${shortDeviceId(conn.peerDeviceId)} - reconnecting`);
      return;
    }
    if (address !== undefined) this.connectionAddresses.set(conn.peerDeviceId, address);
    this.syncManager?.registerConnection(conn);
    this.rememberNameOnceProven(conn);
    this.log(`paired: ${shortDeviceId(conn.peerDeviceId)}`);
  }

  // Ignore: closes the waiting connection and nothing else - nothing is
  // remembered. Safe with nothing pending. expecting is as for acceptPairing.
  rejectPairing(expecting?: string, expired: boolean = false): void {
    const conn = this.pendingPairingConn;
    if (conn !== null && expecting !== undefined && !sameIdentityKey(conn.peerDeviceId, expecting)) return;
    if (conn !== null) {
      // Not for one that only expired: nobody refused it, and a later request is a fresh one.
      if (!expired) this.requestQuiet.quiet(conn.peerDeviceId, QUIET_AFTER_IGNORED_MS);
      // Told too, unless nobody answered: if it trusts this device, that was never
      // going to become a pairing, and it can stop asking (its onUnpaired).
      this.closeAndTell(conn, !expired);
    }
    this.clearPendingPairing();
  }

  // Closes a connection that is not registered: told first that it is no longer
  // trusted here when tell is set (see SyncManager.unpairAndClose).
  private closeAndTell(conn: PeerConnection, tell: boolean): void {
    if (tell && this.syncManager !== null) {
      void this.syncManager.unpairAndClose(conn);
    } else {
      conn.close();
    }
  }

  // The peer removed this device, or ignored its request: drop it here too.
  private async handleUnpaired(deviceId: string): Promise<void> {
    if (!this.trustedDevices.some((d: TrustedDevice) => sameIdentityKey(d.publicKey, deviceId))) return;
    const context = getContext(this) as common.UIAbilityContext;
    await this.trustStore.untrust(context, deviceId);
    this.connectionAddresses.delete(deviceId);
    await this.refreshTrustedDevices();
    this.log(`${shortDeviceId(deviceId)} removed this device - it is no longer trusted here either`);
  }

  // ---- the notification, for a request while the app is out of view ----

  // ---- First launch (ui/onboarding) ----

  // Up a moment after the page, so the sheet rises over it rather than
  // appearing with it.
  private openOnboarding(): void {
    this.onboardingStep = ONB_WELCOME;
    setTimeout(() => { this.onboardingShown = true; }, ONBOARDING_OPEN_DELAY_MS);
  }

  // Agree: the answer is kept, the app starts for real, and the permissions
  // step shows what is already allowed (an upgrade may have both).
  private async agreeToPrivacy(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.privacyAgreed = true;
    this.autoCapture = this.autoCaptureWanted && isPasteboardReadGranted();
    this.onbClipboardAllowed = this.autoCapture;
    this.onbBluetoothAllowed = this.deviceSettings.getBleFallbackSync(context) && isBluetoothGranted();
    this.onboardingStep = ONB_PERMISSIONS;
    try {
      await this.deviceSettings.setPrivacyAgreed(context, true);
    } catch (e) {
      // not kept: the sheet comes back next launch, but this run goes on
    }
    this.startServices(true);
    this.onbNotifyAllowed = this.notifyReceived && (await this.notificationsEnabled());
  }

  // Disagree: ClipLink cannot work without it, so it closes.
  private declinePrivacy(): void {
    (getContext(this) as common.UIAbilityContext).terminateSelf().catch(() => { /* closing anyway */ });
  }

  // The policy in the browser, in the app's language (privacy_url).
  private openPrivacyPolicy(): void {
    const context = getContext(this) as common.UIAbilityContext;
    const url: string = context.resourceManager.getStringSync($r('app.string.privacy_url').id);
    context.openLink(url).catch((err: BusinessError) => {
      this.log(`Could not open the privacy policy: ${err.code} ${err.message}`);
    });
  }

  // The permissions step's clipboard Allow: the same as turning on the Me
  // switch, so the sheet and Me never disagree.
  private async allowClipboardFromOnboarding(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.autoCaptureWanted = true;
    await this.deviceSettings.setAutoCapture(context, true);
    await this.deviceSettings.setPasteboardAsked(context, true);
    const granted: boolean = isPasteboardReadGranted() || (await requestPasteboardRead(context));
    this.autoCapture = granted;
    this.onbClipboardAllowed = granted;
    if (granted) void this.captureOnOpen();
  }

  // The notifications Allow: the system's own prompt, and the Me switch on
  // only if the system said yes.
  private async allowNotifyFromOnboarding(): Promise<void> {
    await this.ensureNotificationPermission();
    if (!(await this.notificationsEnabled())) return;
    this.notifyReceived = true;
    this.onbNotifyAllowed = true;
    await this.deviceSettings.setNotifyReceived(getContext(this) as common.UIAbilityContext, true);
  }

  private async allowBluetoothFromOnboarding(): Promise<void> {
    this.onbBluetoothAllowed = await this.setBleFallback(true);
  }

  private async notificationsEnabled(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch (e) {
      return false;
    }
  }

  // The sheet goes only by Start or Disagree: a swipe down, a tap outside or
  // back never close it. Back on the consent step goes back to the welcome.
  private onOnboardingWillDismiss = (action: DismissSheetAction): void => {
    if (action.reason === DismissReason.PRESS_BACK && this.onboardingStep === ONB_CONSENT) {
      this.onboardingStep = ONB_WELCOME;
    }
  };

  @Builder
  onboardingContent() {
    OnboardingSheet({
      step: $onboardingStep,
      accent: this.accent(),
      accentTint: this.accentTint(),
      clipboardAllowed: this.onbClipboardAllowed,
      notifyAllowed: this.onbNotifyAllowed,
      bluetoothAllowed: this.onbBluetoothAllowed,
      onWebsite: () => { this.openWebsite(); },
      onPolicy: () => { this.openPrivacyPolicy(); },
      onAgree: () => { void this.agreeToPrivacy(); },
      onDisagree: () => { this.declinePrivacy(); },
      onAllowClipboard: () => { void this.allowClipboardFromOnboarding(); },
      onAllowNotify: () => { void this.allowNotifyFromOnboarding(); },
      onAllowBluetooth: () => { void this.allowBluetoothFromOnboarding(); },
      onDone: () => { this.onboardingShown = false; },
    })
  }

  // Local notifications need the user's say-so, asked for once at start so
  // the system's own dialog doesn't pop up in the middle of a pairing.
  private async ensureNotificationPermission(): Promise<void> {
    try {
      if (!(await notificationManager.isNotificationEnabled())) {
        await notificationManager.requestEnableNotification(getContext(this) as common.UIAbilityContext);
      }
    } catch (e) {
      // Refused or unavailable: a request is still there when the app opens.
    }
  }

  // A button of the notification is a WantAgent that starts this ability: the
  // answer arrives in EntryAbility.onNewWant (see networking/PairingActions.ets).
  // HarmonyOS has no button that answers without opening the app.
  private async pairingWantAgent(context: common.UIAbilityContext, action: string, deviceId: string, requestCode: number): Promise<WantAgent> {
    const params: Record<string, Object> = {};
    params[PAIRING_ACTION_PARAM] = action;
    params[PAIRING_DEVICE_PARAM] = deviceId;
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name, parameters: params }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: requestCode,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
    };
    return wantAgent.getWantAgent(info);
  }

  private async postPairingNotification(): Promise<void> {
    const conn = this.pendingPairingConn;
    if (conn === null) return;
    const requester: string = conn.peerDeviceId;
    try {
      if (!(await notificationManager.isNotificationEnabled())) return;
      const context = getContext(this) as common.UIAbilityContext;
      const open: WantAgent = await this.pairingWantAgent(context, PAIRING_ACTION_OPEN, requester, 20);
      const trust: WantAgent = await this.pairingWantAgent(context, PAIRING_ACTION_TRUST, requester, 21);
      const ignore: WantAgent = await this.pairingWantAgent(context, PAIRING_ACTION_IGNORE, requester, 22);
      // Answered, or expired, while the agents were being made.
      if (this.pendingPairingConn !== conn) return;
      const request: notificationManager.NotificationRequest = {
        id: PAIRING_NOTIFICATION_ID,
        // A service reminder, not the default "other": that one is folded into
        // the shade's "more notifications" and never pops up a banner.
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: this.pairingRequestTitle(requester, conn.peerName),
            text: this.str($r('app.string.pairing_request_warning')),
            // The name is whatever that device chose; the fingerprint comes
            // from its id, so the two are shown together.
            additionalText: this.str($r('app.string.pairing_request_fingerprint_line'), deviceFingerprint(requester)),
          },
        },
        wantAgent: open,
        actionButtons: [
          { title: this.str($r('app.string.pairing_trust')), wantAgent: trust },
          { title: this.str($r('app.string.pairing_ignore')), wantAgent: ignore },
        ],
        tapDismissed: true,
        // The same moment the request itself is ignored.
        autoDeletedTime: Date.now() + PAIRING_REQUEST_TTL_MS,
      };
      await notificationManager.publish(request);
    } catch (e) {
      const be = e as BusinessError;
      this.log(`couldn't show the pairing notification: ${be.message ?? e}`);
    }
  }

  private cancelPairingNotification(): void {
    notificationManager.cancel(PAIRING_NOTIFICATION_ID).catch(() => { /* none showing - fine */ });
  }

  // ---- the notification, for an item that arrives while the app is out of view ----

  // One notification, replaced as more arrive: "New from <device>" for the
  // first, "3 new items synced" after. Opening the app (onPageShow) clears it
  // and starts the count over. Only while the process is running - HarmonyOS
  // suspends an app soon after it leaves the screen, and this app has no
  // background-running grant (see the README), so an item sent later is
  // listed, not announced.
  private async notifyReceivedItem(item: SyncedItem): Promise<void> {
    if (!this.notifyReceived) return;
    this.unseenReceived += 1;
    const count: number = this.unseenReceived;
    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      netLog(`new-item notification: enabled=${enabled} count=${count}`);
      if (!enabled) return;
      const context = getContext(this) as common.UIAbilityContext;
      const open: WantAgent = await this.openWantAgent(context, 23);
      // Back in view while the agent was being made.
      if (this.appVisible) return;
      const request: notificationManager.NotificationRequest = {
        id: RECEIVED_NOTIFICATION_ID,
        // See the pairing notification: the default slot is folded away.
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: count === 1
              ? this.str($r('app.string.notif_received_title'), this.sourceLabelFor(item.deviceId))
              : this.countStr($r('app.plural.notif_received_many_title'), count),
            text: this.receivedPreview(item),
          },
        },
        wantAgent: open,
        tapDismissed: true,
      };
      await notificationManager.publish(request);
      netLog('new-item notification: posted');
      if (this.appVisible) this.clearReceivedNotification();
    } catch (e) {
      const be = e as BusinessError;
      this.log(`couldn't show the new-item notification: ${be.message ?? e}`);
    }
  }

  private clearReceivedNotification(): void {
    this.unseenReceived = 0;
    notificationManager.cancel(RECEIVED_NOTIFICATION_ID).catch(() => { /* none showing - fine */ });
  }

  // What the notification says about an item. It can end up on the lock
  // screen, so: no keys or tokens, a link as its host only, and a short first
  // line of text (the same rules as iOS's notification).
  private receivedPreview(item: SyncedItem): string {
    if (item.type === 'image') return this.str($r('app.string.item_image'));
    if (item.type === 'file') return item.preview.length > 0 ? item.preview : this.str($r('app.string.item_file'));
    if (this.looksLikeOpaqueData(item.preview)) return this.str($r('app.string.notif_received_key'));
    const text: string = item.content.trim();
    if (text.startsWith('http://') || text.startsWith('https://')) {
      const host: RegExpMatchArray | null = text.match(/^https?:\/\/([^\/?#\s]+)/);
      return host !== null ? host[1] : this.str($r('app.string.notif_received_link'));
    }
    let firstLine: string = '';
    for (const line of text.split('\n')) {
      if (line.trim().length > 0) {
        firstLine = line.trim();
        break;
      }
    }
    if (firstLine.length === 0) return this.str($r('app.string.notif_received_text'));
    return firstLine.length > NOTIFICATION_PREVIEW_CHARS ? `${firstLine.slice(0, NOTIFICATION_PREVIEW_CHARS)}…` : firstLine;
  }

  // A notification that only brings the app up: its Want carries no
  // parameters, so EntryAbility.onNewWant has nothing to act on.
  private async openWantAgent(context: common.UIAbilityContext, requestCode: number): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: requestCode,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
    };
    return wantAgent.getWantAgent(info);
  }

  // Bluetooth only (see IpLinkGate): closed before the handshake, with no
  // reader attached, so nothing moves over IP. The address (asked for first,
  // as a closed socket has none) is for the log only.
  private refuseInbound(conn: socket.TCPSocketConnection): void {
    const address: Promise<string> = conn.getRemoteAddress()
      .then((addr: socket.NetAddress) => addr.address)
      .catch(() => 'unknown');
    conn.close().catch(() => { /* already closed - fine */ });
    address.then((remoteAddress: string) => { this.ipLinks.allows(remoteAddress, 'inbound TCP from'); });
  }

  private async connectToBeacon(beacon: PeerBeacon): Promise<void> {
    if (!this.ipLinks.allows(deviceFingerprint(beacon.deviceId), 'dial to')) return;
    try {
      const link = await connectTcp(beacon.senderIp, beacon.tcpPort);
      const identity = new DeviceIdentity();
      const context = getContext(this) as common.UIAbilityContext;
      const report = new HandshakeReport();
      const conn = await PeerConnection.create(link, identity, this.trustStore, context, this.blockCheck(), this.passphraseKeyStore, this.ownDeviceName(), report);
      if (conn === null) {
        link.close().catch(() => { /* already closed - fine */ });
        netLog(`dial ${beacon.senderIp}:${beacon.tcpPort} (${deviceFingerprint(beacon.deviceId)}): no usable handshake (${report.timedOut ? 'no answer' : 'peer closed, or refused locally'})`);
        this.log(`connect failed: ${shortDeviceId(beacon.deviceId)}`);
        return;
      }
      // Beacons are unsigned: anyone on the LAN can send one naming a trusted
      // device with an address of its own. What answered must be the device
      // that was dialled - anything else is dropped, never turned into a
      // pairing prompt that looks as if this phone had asked for it.
      if (dialAnswer(beacon.deviceId, conn.peerDeviceId) === 'drop') {
        netLog(`dial ${beacon.senderIp}:${beacon.tcpPort}: answered by ${deviceFingerprint(conn.peerDeviceId)}, not ${deviceFingerprint(beacon.deviceId)} - dropped`);
        conn.close();
        return;
      }
      this.handleNewConnection(conn, beacon.senderIp);
    } catch (e) {
      const be = e as BusinessError;
      netLog(`dial ${beacon.senderIp}:${beacon.tcpPort} (${deviceFingerprint(beacon.deviceId)}): TCP connect failed - ${be.code} ${be.message}`);
      this.log(`connect error (${beacon.senderIp}:${beacon.tcpPort}): ${be.message}`);
    }
  }

  // The BLE fallback, once the keys are read and ownDeviceId is known. Runs
  // only while the page is in view (onPageShow/onPageHide).
  private async startBle(): Promise<void> {
    if (this.bleController !== null) return;
    const context = getContext(this) as common.UIAbilityContext;
    let pruned: boolean = false;
    try {
      await this.bleKeys.load(context);
      const trusted: TrustedDevice[] = await this.trustStore.getAllTrustedDevices(context);
      pruned = await this.bleKeyExchange.keepOnly(trusted.map((d: TrustedDevice) => d.publicKey));
    } catch (e) {
      netLog(`ble: keys unreadable - ${JSON.stringify(e)}`);
      return;
    }
    this.bleController = makeBleController({
      opener: {
        context: context, trustStore: this.trustStore, passphraseKeyStore: this.passphraseKeyStore,
        isBlocked: this.blockCheck(), ownName: () => this.ownDeviceName(),
        register: (conn: PeerConnection) => { this.handleNewConnection(conn, null); },
        closed: () => {},
      },
      keys: this.bleKeys,
      syncManager: () => this.syncManager,
      ownDeviceId: () => this.ownDeviceId,
      isBlockedNow: (deviceId: string) => this.isBlockedNow(deviceId),
      connectingTo: this.connectingTo,
      log: (message: string) => { netLog(message); },
    });
    this.refreshBleGate();
    netLog(`ble: ready ownGen=${this.bleKeys.ring.newest?.gen ?? 0} peers=${this.bleKeys.ring.state.peers.length} pruned=${pruned}`);
    this.bleGate.attach(this.bleController);
  }

  // The Me switch and the permission, read again. Never asks.
  private refreshBleGate(): void {
    const context = getContext(this) as common.UIAbilityContext;
    this.bleGate.setChoice(this.deviceSettings.getBleFallbackSync(context), isBluetoothGranted());
    this.bleSwitchOn = this.bleGate.switchedOn;
  }

  // The Me switch, and the first-launch sheet's Allow. Turning it on asks for
  // the permission if it is not held; a refusal puts the switch back.
  private async setBleFallback(value: boolean): Promise<boolean> {
    const context = getContext(this) as common.UIAbilityContext;
    this.bleSwitchOn = value;
    this.bleGate.setWanted(value);
    await this.deviceSettings.setBleFallback(context, value);
    if (value) this.bleGate.setGranted(isBluetoothGranted() || (await requestBluetooth(context)));
    this.bleSwitchOn = this.bleGate.switchedOn;
    return this.bleSwitchOn;
  }

  // Off-LAN reconnect: for trusted peers whose only known address is a
  // cached one (e.g. a Tailscale IP, learned at pairing time or seen in a
  // beacon) rather than something LAN discovery can actually hear, dial out
  // periodically instead of waiting for a beacon that will never arrive
  // off-LAN - mirrors Program.cs's own off-LAN reconnect loop.
  private async reconnectOffLanPeers(): Promise<void> {
    if (this.ownDeviceId.length === 0) {
      // Identity hasn't resolved yet (this fires very early relative to the
      // async key lookup - both aboutToAppear's cold-start call, now
      // sequenced after it, AND onPageShow's, which is NOT, can still race
      // it). Every tie-breaker comparison below is against ownDeviceId, so
      // running this now would just compare against '' and get every
      // peer's key wrong (">= ours" for literally any non-empty key) -
      // bail instead of doing a guaranteed-wrong pass; the 30s interval or
      // the next onPageShow will retry once it's actually set.
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const devices = await this.trustStore.getTrustedDevicesWithAddress(context);
    netLog(`reconnectOffLanPeers: ownId=${deviceFingerprint(this.ownDeviceId)} ${devices.length} trusted-with-address device(s)`);
    for (const device of devices) {
      const shortId = deviceFingerprint(device.publicKey);
      if (device.publicKey === this.ownDeviceId) continue;
      if (this.syncManager?.hasIpLink(device.publicKey)) {
        netLog(`  ${shortId}: already connected, skipping`);
        continue;
      }
      if (this.connectingTo.has(device.publicKey)) {
        netLog(`  ${shortId}: already attempting, skipping`);
        continue;
      }
      // Same tie-breaker as maybeAutoConnect - only the smaller-key side
      // initiates, so both sides don't simultaneously dial each other.
      if (device.publicKey >= this.ownDeviceId) {
        netLog(`  ${shortId}: peer key >= ours, expecting THEM to reconnect to us instead`);
        continue;
      }
      if (device.address === undefined || device.address === null || device.address.length === 0) {
        netLog(`  ${shortId}: no cached address, can't dial - needs one more successful connection to backfill`);
        continue;
      }

      netLog(`  ${shortId}: dialing ${device.address}:${TCP_PORT}`);
      this.connectingTo.add(device.publicKey);
      try {
        const outcome = await this.connectToAddress(device.address, TCP_PORT, false, device.publicKey);
        netLog(`  ${shortId}: dial ${outcome}`);
        if (outcome === 'unreachable' || outcome === 'silent') this.bleController?.ipFailed(device.publicKey);
      } finally {
        this.connectingTo.delete(device.publicKey);
      }
    }
  }

  // How a dial ended (see DialOutcome). The periodic off-LAN reconnect loop
  // only logs it; pairByAddress/scanToPair turn it into a message that says
  // which step actually failed. forPairing also waits to see whether the
  // other side kept the connection (see PeerConnection.waitForPeerVerdict):
  // without that, a device that refused this one still looked like a
  // success here, and the Pairing screen raised an Accept prompt for a
  // connection that was already closed - accepting it wrote trust on this
  // side only.
  // `expected`: the device this dial is for (the off-LAN redial of a trusted
  // one) - whatever else answers at its old address is dropped, as for a
  // beacon's dial (see connectToBeacon and DialAnswer), and that address is
  // forgotten so it is not dialled again every 30 s.
  private async connectToAddress(address: string, port: number, forPairing: boolean = false,
    expected: string | null = null): Promise<DialOutcome> {
    const peer: string = expected !== null ? deviceFingerprint(expected) : address;
    if (!this.ipLinks.allows(peer, 'dial to')) return 'unreachable';
    let client: TcpSocketAdapter;
    try {
      client = await connectTcp(address, port);
    } catch (e) {
      netLog(`connectToAddress ${address}:${port}: TCP connect failed - ${JSON.stringify(e)}`);
      return 'unreachable';
    }
    try {
      const identity = new DeviceIdentity();
      const context = getContext(this) as common.UIAbilityContext;
      const report = new HandshakeReport();
      const conn = await PeerConnection.create(client, identity, this.trustStore, context, this.blockCheck(), this.passphraseKeyStore, this.ownDeviceName(), report);
      if (conn === null) {
        netLog(`connectToAddress ${address}:${port}: TCP connected but no usable handshake (${report.timedOut ? 'no answer' : 'peer closed, or refused locally'})`);
        client.close().catch(() => { /* already closed - fine */ });
        return report.timedOut ? 'silent' : 'refused';
      }
      if (expected !== null && dialAnswer(expected, conn.peerDeviceId) === 'drop') {
        netLog(`connectToAddress ${address}:${port}: answered by ${deviceFingerprint(conn.peerDeviceId)}, not ${deviceFingerprint(expected)} - dropped, and that stale address forgotten`);
        conn.close();
        void this.trustStore.forgetAddress(context, expected, address).then((forgot: boolean) => {
          if (forgot) void this.refreshTrustedDevices();
        });
        return 'refused';
      }
      let verdict: PeerVerdict | null = null;
      if (forPairing) {
        verdict = await conn.waitForPeerVerdict(PEER_VERDICT_WAIT_MS);
        netLog(`connectToAddress ${address}:${port}: peer verdict ${verdict}`);
        if (verdict === 'closed') {
          conn.close();
          // Closed because it's already holding a request from this same
          // device (e.g. its own beacon-triggered dial got there first) -
          // and that request is the Accept prompt showing here right now.
          const pending: PeerConnection | null = this.pendingPairingConn;
          if (pending !== null && pending.peerDeviceId === conn.peerDeviceId) return 'prompt';
          return 'refused';
        }
      }
      netLog(`connectToAddress ${address}:${port}: handshake succeeded, peer=${deviceFingerprint(conn.peerDeviceId)} wasAlreadyTrusted=${conn.wasAlreadyTrusted}`);
      this.handleNewConnection(conn, address);
      if (!conn.wasAlreadyTrusted) {
        // handleNewConnection drops a second candidate while another
        // device's request is still showing.
        return this.pendingPairingConn === conn ? 'prompt' : 'busy';
      }
      if (conn.newlyTrustedViaPassphrase) return 'passcode';
      // Trusted here but silent there: it's holding this as a pairing
      // request, not using it as a connection.
      return verdict === 'quiet' ? 'awaiting-other' : 'connected';
    } catch (e) {
      netLog(`connectToAddress ${address}:${port}: handshake threw - ${JSON.stringify(e)}`);
      client.close().catch(() => { /* already closed - fine */ });
      return 'refused';
    }
  }

  // Trusting a freshly-discovered device also immediately attempts to
  // connect to it (rather than waiting for its next beacon) - feels more
  // responsive when the user just tapped Trust specifically to connect.
  // No name is stored from the beacon (it's unsigned) - the connection that
  // follows stores the device's own, once its first envelope decrypts (see
  // rememberNameOnceProven).
  async trustAndConnect(beacon: PeerBeacon): Promise<void> {
    if (this.isBlockedNow(beacon.deviceId)) {
      promptAction.showToast({ message: $r('app.string.toast_unblock_first') });
      return;
    }
    this.requestQuiet.release(beacon.deviceId); // the user asked for it
    const context = getContext(this) as common.UIAbilityContext;
    await this.trustStore.trust(context, beacon.deviceId, beacon.senderIp);
    await this.refreshTrustedDevices();
    await this.connectToBeacon(beacon);
  }

  async untrustDevice(deviceId: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await this.trustStore.untrust(context, deviceId);
    // Still trusted at the other end, it redials, and each connection used to be a
    // new request here: quiet for a while (see RequestQuiet).
    // Its live connection goes too, as on Windows: left open, it kept
    // receiving everything sent from here, and could still ask for any
    // stored file. So does a pairing request from it, should one be waiting.
    // It is told it was removed first, so it drops this device too and stops
    // redialling.
    if (this.syncManager?.isConnected(deviceId) ?? false) {
      this.syncManager?.unpair(deviceId);
    } else {
      // Not connected, so it cannot be told now: its next connection is answered with
      // "unpair" instead of a prompt, once (see RequestQuiet).
      this.requestQuiet.quiet(deviceId, QUIET_AFTER_REMOVED_MS, true);
    }
    if (this.pendingPairingConn?.peerDeviceId === deviceId) this.rejectPairing();
    await this.refreshTrustedDevices();
    // No toast: the device leaves "trusted" - or, if it is still beaconing,
    // comes back as "discovered" with a Trust button, which is the answer.
    this.log(`untrusted ${shortDeviceId(deviceId)}`);
  }

  // Blocking a trusted device also removes it, so that one asks first.
  confirmBlockDevice(deviceId: string): void {
    const trusted: boolean = this.trustedDevices.some((d: TrustedDevice) => d.publicKey === deviceId);
    if (!trusted) {
      void this.blockDevice(deviceId);
      return;
    }
    this.getUIContext().showAlertDialog({
      title: this.str($r('app.string.dialog_block_title'), this.peerLabel(deviceId)),
      message: $r('app.string.dialog_block_message'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.devices_block'), fontColor: $r('sys.color.warning'), action: () => { void this.blockDevice(deviceId); } },
    });
  }

  // Blocks a device: no pairing request from it is shown, it is never dialled
  // or auto-trusted, and a handshake from it is refused before anything else
  // is decided. A blocked device is not a trusted one, so blocking also
  // removes its trust and closes its connection - it must stop receiving what
  // is copied here - and a request from it that is waiting goes too. Not the
  // same as ignoring a request (rejectPairing), which remembers nothing. It
  // blocks this KEY only: a device that makes itself a new identity is a new
  // device.
  async blockDevice(deviceId: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    // Its name before the trust record goes, so the blocked row still has one.
    const name: string | null = this.peerName(deviceId, null);
    // Blocked first: the next handshake from it is refused from here on,
    // whatever the rest of this takes to finish.
    await this.blockStore.block(context, deviceId, name !== null ? name : undefined);
    await this.refreshBlockedDevices();
    await this.trustStore.untrust(context, deviceId);
    this.syncManager?.disconnect(deviceId);
    this.connectionAddresses.delete(deviceId);
    const pending = this.pendingPairingConn;
    if (pending !== null && sameIdentityKey(pending.peerDeviceId, deviceId)) this.rejectPairing();
    await this.refreshTrustedDevices();
    this.log(`blocked ${shortDeviceId(deviceId)}`);
  }

  // Lets a blocked device be heard again. It is not trusted again: it has to
  // pair like any other.
  async unblockDevice(deviceId: string): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    await this.blockStore.unblock(context, deviceId);
    await this.refreshBlockedDevices();
    this.log(`unblocked ${shortDeviceId(deviceId)}`);
  }

  // Recomputes the QR/manual pairing payload - called whenever ownDeviceId,
  // tailscaleIp or the device name changes, since the QR code needs to
  // reflect whichever is current rather than whatever was true when the
  // screen first opened.
  private refreshPairingPayload(): void {
    const pairingInfo: PairingInfo = { PublicKey: this.ownDeviceId };
    if (this.tailscaleIp.length > 0) {
      pairingInfo.Address = this.tailscaleIp;
    }
    const name: string | null = this.ownDeviceName();
    if (name !== null) {
      pairingInfo.Name = name;
    }
    this.myPairingPayload = JSON.stringify(pairingInfo);
  }

  private async loadTailscaleIp(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.tailscaleIp = await this.deviceSettings.getTailscaleIp(context);
    this.refreshPairingPayload();
  }

  private async loadSyncSettings(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    this.autoApply = await this.deviceSettings.getAutoApply(context);
    this.syncManager?.setAutoApply(this.autoApply);
    this.noticeOnOpen = await this.deviceSettings.getNoticeNewCopies(context);
    this.notifyReceived = await this.deviceSettings.getNotifyReceived(context);
    this.autoCaptureWanted = await this.deviceSettings.getAutoCapture(context);
    // Clipboard access is asked for by the first-launch sheet's permissions
    // step, and after that only by the switch in Me. Before the policy is
    // agreed to, not even checked.
    if (!this.privacyAgreed) return;
    this.autoCapture = this.autoCaptureWanted && isPasteboardReadGranted();
    void this.captureOnOpen();
    // onPageShow has usually already run by now using the default (on), so
    // settle the hint against the real setting.
    this.pendingChange = this.noticeOnOpen && this.watcher.hasUnseenChange();
  }

  private async setAutoApply(value: boolean): Promise<void> {
    this.autoApply = value;
    this.syncManager?.setAutoApply(value);
    const context = getContext(this) as common.UIAbilityContext;
    await this.deviceSettings.setAutoApply(context, value);
  }

  // The Me switch. The switch shows what was chosen at once; if the system
  // then refuses clipboard access, it goes back, with the reason.
  private async setAutoCapture(value: boolean): Promise<void> {
    this.autoCapture = value;
    this.autoCaptureWanted = value;
    const context = getContext(this) as common.UIAbilityContext;
    await this.deviceSettings.setAutoCapture(context, value);
    if (!value) return;
    if (!isPasteboardReadGranted() && !(await requestPasteboardRead(context))) {
      this.autoCapture = false;
      promptAction.showToast({ message: $r('app.string.toast_clipboard_access_off') });
      return;
    }
    void this.captureOnOpen();
  }

  // Sends what was copied in another app, by itself, when ClipLink comes
  // forward or while it is in front (a copy beside it: the watcher's callback
  // in startServices) - the moments HarmonyOS lets it (READ_PASTEBOARD, in use
  // only; nothing is read in the background). Only if the user wants it and the
  // system has granted it; only if the clipboard has changed since the last
  // look (getChangeCount needs no permission, and the last look is saved, so a
  // restart does not send the same copy again); and not before the key and the
  // sync engine exist - startup calls this again when they do.
  private async captureOnOpen(): Promise<void> {
    if (this.captureBusy) {
      // Copied again while the last copy was still going out: sent after it.
      this.captureQueued = true;
      return;
    }
    if (!this.appVisible || !this.autoCaptureWanted) return;
    if (this.syncManager === null || this.ownDeviceId.length === 0) return;
    if (!isPasteboardReadGranted() || !this.watcher.hasUnseenChange()) return;
    this.captureBusy = true;
    let read: boolean = true;
    try {
      netLog('auto-capture: reading the clipboard');
      read = await this.syncClipboard('auto');
    } finally {
      this.captureBusy = false;
    }
    if (this.captureQueued) {
      this.captureQueued = false;
      void this.captureOnOpen();
      return;
    }
    // A read that failed left the change unseen (and its hint up): tried once
    // more a moment later, rather than the copy being lost until a Paste tap.
    if (!read && !this.captureRetried) {
      this.captureRetried = true;
      setTimeout(() => { void this.captureOnOpen(); }, 1000);
    }
  }

  // Before a received item is written to the clipboard (SyncManager's
  // ClipboardHooks.beforeWrite, inside its clipboard lock): a copy made here
  // and not dealt with yet goes out first, so the write does not bury it
  // unsent. Only when ClipLink may read the clipboard by itself (in front, the
  // setting on, the permission granted); otherwise the write goes ahead as
  // before.
  private async captureBeforeApply(): Promise<void> {
    if (!this.appVisible || !this.autoCaptureWanted || this.ownDeviceId.length === 0) return;
    if (!isPasteboardReadGranted() || !this.watcher.hasUnseenChange()) return;
    netLog('auto-capture: reading the clipboard before a received item replaces it');
    await this.captureNow('auto');
  }

  private async setNotifyReceived(value: boolean): Promise<void> {
    this.notifyReceived = value;
    // Asked for at start (or in the first-launch sheet) already; this is the
    // second chance for someone who said no then and has turned it on now.
    if (value) void this.ensureNotificationPermission();
    const context = getContext(this) as common.UIAbilityContext;
    await this.deviceSettings.setNotifyReceived(context, value);
  }

  private async setNoticeNewCopies(value: boolean): Promise<void> {
    this.noticeOnOpen = value;
    // Turning it back on should point at a copy made while it was off.
    this.pendingChange = value && this.watcher.hasUnseenChange();
    const context = getContext(this) as common.UIAbilityContext;
    await this.deviceSettings.setNoticeNewCopies(context, value);
  }

  private async setBottomGlow(value: boolean): Promise<void> {
    this.bottomGlowOn = value;
    await this.deviceSettings.setBottomGlow(getContext(this) as common.UIAbilityContext, value);
  }

  private async saveCardTransparency(percent: number): Promise<void> {
    await this.deviceSettings.setCardTransparency(getContext(this) as common.UIAbilityContext, percent);
  }

  private async setAccentTheme(key: string): Promise<void> {
    if (key === this.selectedThemeKey()) return;
    this.accentTheme = key;
    const context = getContext(this) as common.UIAbilityContext;
    await this.deviceSettings.setAccentTheme(context, key);
  }

  // IPv4 only and no loopback, matching Android's localAddresses(). Includes
  // any VPN interface the system reports as a network (e.g. Tailscale).
  private refreshLocalAddresses(): void {
    try {
      const found: string[] = [];
      for (const net of connection.getAllNetsSync()) {
        const props = connection.getConnectionPropertiesSync(net);
        for (const link of props.linkAddresses) {
          const addr: string = link.address.address;
          if (addr.includes(':') || addr.startsWith('127.') || found.includes(addr)) continue;
          found.push(addr);
        }
      }
      this.localAddresses = found;
    } catch (e) {
      this.localAddresses = [];
    }
  }

  // Asked first, like Clear synced history.
  private confirmClearPassphrase(): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.dialog_clear_passcode_title'),
      // Title only: message is required by the type, empty shows no body.
      message: '',
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.common_clear'), fontColor: $r('sys.color.warning'), action: () => { void this.clearPassphrase(); } },
    });
  }

  async clearPassphrase(): Promise<void> {
    // Before any await, so a Set still deriving its key sees it - see
    // passphraseClearGen.
    this.passphraseClearGen++;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      await this.passphraseKeyStore.clearPassphrase(context);
      this.passcodeChanging = false;
      this.passphraseInput = '';
      // On with no passcode means nothing: the switch goes off with it.
      if (this.autoConnectOn) {
        await this.applyAutoConnect(false);
      } else {
        await this.refreshPassphraseState();
      }
    } catch (e) {
      const be = e as BusinessError;
      promptAction.showToast({ message: this.str($r('app.string.toast_passcode_clear_failed'), `${be.message ?? e}`), duration: 3000 });
    }
  }

  private confirmClearHistory(): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.dialog_clear_history_title'),
      message: $r('app.string.dialog_clear_history_message'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.common_clear_all'), fontColor: $r('sys.color.warning'), action: () => { void this.clearSyncedHistory(); } },
    });
  }

  private async clearSyncedHistory(): Promise<void> {
    // An open preview would be left showing an item that no longer exists.
    if (this.syncedNavStack.size() > 1) {
      this.dropItemDetail();
    }
    this.selectedItemId = '';
    // Emptied before the await, so an item that arrives while the clear is
    // running (and is saved after it) stays listed instead of being wiped.
    // The list can hold more than the capped history, so what it showed is
    // tombstoned too.
    const listedKeys: string[] = this.syncedItems.map((i: SyncedItem) => i.id);
    const cleared: SyncedItem[] = this.syncedItems;
    this.syncedItems = [];
    this.dropTransfersOf(cleared);
    await this.syncManager?.clearHistory(listedKeys);
    promptAction.showToast({ message: $r('app.string.toast_history_cleared') });
  }

  // Asked first, like Clear synced history - Delete also sits in the
  // preview's title bar, where a stray tap is easy.
  private confirmDeleteItem(item: SyncedItem): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.dialog_delete_item_title'),
      message: $r('app.string.dialog_delete_item_message'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.action_delete'), fontColor: $r('sys.color.warning'), action: () => { void this.deleteItem(item); } },
    });
  }

  // Never the clipboard. Peers that speak sync v2 delete the item too. A card
  // stands for every item with its content (see foldTwins), so all of them
  // go: a hidden twin left behind would show up as the deleted item coming
  // back.
  private async deleteItem(item: SyncedItem): Promise<void> {
    const keys: Set<string> = new Set<string>(twinIds<SyncedItem>(this.syncedItems, item.id, syncedItemKey));
    const syncManager: SyncManager | null = this.syncManager;
    if (syncManager !== null) {
      for (const key of await syncManager.twinKeys(item.id)) keys.add(key);
      await syncManager.deleteEntries(Array.from(keys));
    }
    this.forgetItems(Array.from(keys));
  }

  // Takes these items (by id) out of the list, here or at a peer's request.
  private forgetItems(ids: string[]): void {
    const gone: Set<string> = new Set<string>(ids);
    const previewOpen: boolean = this.syncedNavStack.size() > 1 && gone.has(this.selectedItemId);
    const kept: SyncedItem[] = this.syncedItems.filter((i: SyncedItem) => !gone.has(i.id));
    if (kept.length !== this.syncedItems.length) {
      const removed: SyncedItem[] = this.syncedItems.filter((i: SyncedItem) => gone.has(i.id));
      this.syncedItems = kept;
      this.dropTransfersOf(removed);
    }
    if (previewOpen && !this.isSplitLayout()) {
      this.closeItemDetail();
    } else if (previewOpen) {
      // Left open in the one-column layout before the window widened. Its
      // page is transparent now (a DIALOG destination, see syncedPageMap), so
      // coming back to one column would show a blurred list under an empty
      // page instead of the list.
      this.dropItemDetail();
    }
    // The split's preview moves on to the next item by itself (previewItem).
    if (gone.has(this.selectedItemId)) this.selectedItemId = '';
  }

  // The bars of files these items (just taken out of the list) showed, unless
  // a card still listed shows the same file: nothing would finish them now,
  // and a receiving one kept the transfer ticker running for good. Only these
  // files: a stream that began before its entry was listed keeps its bar.
  private dropTransfersOf(removed: SyncedItem[]): void {
    if (this.transfers.size === 0) return;
    const listed: Set<string> = new Set<string>(this.syncedItems.map((i: SyncedItem) => this.fileHashKey(i)));
    for (const item of removed) {
      const fileHash: string = this.fileHashKey(item);
      if (fileHash !== '' && !listed.has(fileHash)) this.transfers.delete(fileHash);
    }
  }

  async saveTailscaleIp(): Promise<void> {
    if (this.savingTailscaleIp) return; // already running - ignore a double-tap
    this.savingTailscaleIp = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const trimmed = this.tailscaleIp.trim();
      await this.deviceSettings.setTailscaleIp(context, trimmed);
      this.tailscaleIp = trimmed;
      this.refreshPairingPayload();
      promptAction.showToast({ message: trimmed.length > 0 ? $r('app.string.toast_tailscale_saved') : $r('app.string.toast_tailscale_cleared') });
      // Back to Me, so it is clear it took (unless the user already left).
      if (this.meScreen === 'network') this.setMeScreen('main');
    } catch (e) {
      const be = e as BusinessError;
      promptAction.showToast({ message: this.str($r('app.string.toast_save_failed'), `${be.message ?? e}`), duration: 3000 });
    } finally {
      this.savingTailscaleIp = false;
    }
  }

  // Empty saves "no override" - the system's name is used again. Trimmed and
  // capped here, so the field shows exactly what will be sent. Beacons read
  // it fresh (see startDiscovery); the next handshake picks it up too.
  async saveDeviceName(): Promise<void> {
    if (this.savingDeviceName) return; // already running - ignore a double-tap
    this.savingDeviceName = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const saved: string = normalizeDeviceName(this.deviceNameInput) ?? '';
      await this.deviceSettings.setDeviceName(context, saved);
      this.deviceNameOverride = saved;
      this.deviceNameInput = saved;
      this.refreshPairingPayload();
      // No toast: back to Me, whose row shows the name (unless the user already left).
      if (this.meScreen === 'devicename') this.setMeScreen('main');
    } catch (e) {
      const be = e as BusinessError;
      promptAction.showToast({ message: this.str($r('app.string.toast_save_failed'), `${be.message ?? e}`), duration: 3000 });
    } finally {
      this.savingDeviceName = false;
    }
  }

  // Only the latest call writes cachedProof: a slower earlier one (e.g. the
  // startup refresh, or the one after a Change) finishing after a Clear
  // would otherwise put the old proof back into the beacons.
  private async refreshPassphraseState(): Promise<void> {
    const gen = ++this.passphraseStateGen;
    const context = getContext(this) as common.UIAbilityContext;
    const has = await this.passphraseKeyStore.hasPassphrase(context);
    let proof: string | null = null;
    if (has && this.ownDeviceId.length > 0) {
      const key = await this.passphraseKeyStore.getKey(context);
      if (key !== null) {
        proof = await this.passphraseKeyStore.computeProof(key, this.ownDeviceId);
      }
    }
    if (gen !== this.passphraseStateGen) return;
    this.hasPassphrase = has;
    this.cachedProof = proof;
  }

  async setPassphrase(): Promise<void> {
    if (this.settingPassphrase) return; // already running - ignore a double-tap
    const passphrase = this.passphraseInput.trim();
    if (passphrase.length === 0) {
      promptAction.showToast({ message: $r('app.string.toast_passcode_empty') });
      return;
    }
    // PassphraseKeyStore.setPassphrase runs PBKDF2 at 210,000 iterations
    // (fixed to match the Windows side - see PassphraseKeyStore.ets) via
    // cryptoFramework, in a TaskPool worker - this can take several seconds
    // on-device. Without this pending state the button looked broken:
    // nothing visibly happened until it finally resolved.
    this.settingPassphrase = true;
    const clearGen: number = this.passphraseClearGen;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const stored: boolean = await this.passphraseKeyStore.setPassphrase(context, passphrase, () => clearGen === this.passphraseClearGen);
      if (!stored) return; // cleared while deriving - the Clear stands
      this.passphraseInput = '';
      this.passcodeChanging = false;
      // The passcode Auto connect asked for: now it can go on.
      if (this.autoConnectAsking) {
        this.autoConnectAsking = false;
        await this.applyAutoConnect(true);
      } else {
        await this.refreshPassphraseState();
      }
    } catch (e) {
      const be = e as BusinessError;
      promptAction.showToast({ message: this.str($r('app.string.toast_passcode_set_failed'), `${be.message ?? e}`), duration: 3000 });
    } finally {
      this.settingPassphrase = false;
    }
  }

  // Auto connect's switch flipped (see identity/AutoConnect.ets).
  private onAutoConnectToggle(turnOn: boolean): void {
    switch (autoConnectStep(turnOn, this.hasPassphrase)) {
      case 'enable':
        void this.applyAutoConnect(true);
        break;
      case 'ask-passcode':
        this.passphraseInput = '';
        this.autoConnectAsking = true;
        break;
      default:
        this.endPasscodeEdit();
        void this.applyAutoConnect(false);
        break;
    }
  }

  // Stores the switch and makes the proofs follow it: off, beacons and
  // handshakes carry no proof and no beacon is auto-trusted.
  private async applyAutoConnect(on: boolean): Promise<void> {
    this.autoConnectOn = on;
    this.passphraseKeyStore.enabled = on;
    try {
      await this.deviceSettings.setAutoConnect(getContext(this) as common.UIAbilityContext, on);
    } catch (e) {
      netLog(`auto connect: could not store ${on}: ${JSON.stringify(e)}`);
    }
    await this.refreshPassphraseState();
  }

  // Leaves a passcode being typed: a new one (Change) or the first one the
  // switch asked for (which leaves the switch off).
  private endPasscodeEdit(): void {
    this.passcodeChanging = false;
    this.autoConnectAsking = false;
    this.passphraseInput = '';
  }

  // Mirrors Program.cs's auto-trust block in discovery.PeerDiscovered: if
  // this device wasn't already trusted, but it proved knowledge of the same
  // passphrase we have configured, trust it now - an alternative to QR/
  // manual pairing for "these are all my own devices". Excludes our own id
  // for the same reason Windows does: UDP broadcasts loop back to the
  // sender on localhost.
  private async maybeAutoTrustViaPassphrase(beacon: PeerBeacon): Promise<void> {
    if (!this.autoConnectOn) return; // Auto connect off: as if no passcode were set
    if (beacon.deviceId === this.ownDeviceId) return;
    if (this.isBlockedNow(beacon.deviceId)) return; // a blocked device is never auto-trusted
    if (beacon.proof === null) return;
    const context = getContext(this) as common.UIAbilityContext;
    if (await this.trustStore.isTrusted(context, beacon.deviceId)) return;
    const key = await this.passphraseKeyStore.getKey(context);
    if (key === null) return;
    const verified = await this.passphraseKeyStore.verifyProof(key, beacon.deviceId, beacon.proof);
    if (!verified) return;
    this.log(`auto-trusting ${shortDeviceId(beacon.deviceId)} (shared passcode)`);
    // The proof covers the device id only, not the name beside it - that
    // waits for a connection's first decrypted envelope (see
    // TrustedDevice.name).
    await this.trustStore.trust(context, beacon.deviceId, beacon.address ?? undefined);
    await this.refreshTrustedDevices();
  }

  // Manual pairing via QR: scans another device's pairing code (shown via
  // its own "Show My QR Code" - see myPairingPayload/QRCode in meTab below)
  // and trusts it. Accepts either the {PublicKey, Address} JSON payload
  // this device (and Windows's QrCodeForm) produce, or a bare public key
  // string, matching the same flexible-payload handling Program.cs's
  // trust_device IPC command does for a pasted key.
  // Scanning is now purely "how do I find the other device's address" -
  // NOT "trust it". It never writes to the trust store directly; it dials
  // the scanned address (same as Pair by Address below) and lets the
  // normal handleNewConnection accept/reject prompt decide, so scanning
  // someone's code alone can no longer trust them unilaterally the way it
  // used to.
  // Every address worth trying for a peer, best-first. A QR code (and the
  // trust store) carries whatever the peer ADVERTISES for itself, which is
  // its Tailscale IP when it has one configured - and that address is
  // useless if Tailscale isn't up on THIS device. Any LAN address we've
  // actually received a beacon from is both more likely to work and
  // cheaper, so it goes first.
  private addressCandidatesFor(deviceId: string, advertised: string | undefined): string[] {
    const candidates: string[] = [];
    if (deviceId.length > 0) {
      for (const b of this.receivedBeacons) {
        if (b.deviceId !== deviceId) continue;
        if (b.senderIp.length > 0 && !candidates.includes(b.senderIp)) candidates.push(b.senderIp);
      }
    }
    if (advertised !== undefined && advertised.length > 0 && !candidates.includes(advertised)) {
      candidates.push(advertised);
    }
    return candidates;
  }

  // Tries each candidate in order, stopping at the first that completes a
  // handshake. If none does, report the most informative failure: a
  // refusal (ClipLink answered) over silence (something answered) over
  // unreachable.
  private async connectToFirstReachable(candidates: string[], port: number): Promise<DialResult> {
    let outcome: DialOutcome = 'unreachable';
    for (const addr of candidates) {
      const tried = await this.connectToAddress(addr, port, true);
      if (tried !== 'unreachable' && tried !== 'refused' && tried !== 'silent') {
        return { address: addr, outcome: tried };
      }
      if (tried === 'refused' || (tried === 'silent' && outcome === 'unreachable')) outcome = tried;
    }
    return { address: this.joinAddresses(candidates), outcome: outcome };
  }

  // The pairing screen's feedback for a dial: one message per way it can
  // end (see DialOutcome), so it says which step actually failed.
  private pairingOutcomeMessage(result: DialResult): string {
    switch (result.outcome) {
      case 'connected':
        return this.str($r('app.string.outcome_connected'), result.address);
      case 'passcode':
        return this.str($r('app.string.outcome_passcode'), result.address);
      case 'prompt':
        return this.str($r('app.string.outcome_prompt'), result.address);
      case 'awaiting-other':
        return this.str($r('app.string.outcome_awaiting_other'), result.address);
      case 'busy':
        return this.str($r('app.string.outcome_busy'));
      case 'refused':
        return this.str($r('app.string.outcome_refused'), result.address);
      case 'silent':
        return this.str($r('app.string.outcome_silent'), result.address);
      default:
        return this.str($r('app.string.outcome_unreachable'), result.address);
    }
  }

  // How a scan or a pairing link went (it used to be a line under the old
  // tiles): a toast, as for Enter address.
  private pairingToast(message: string): void {
    promptAction.showToast({ message: message, duration: 3500 });
  }

  async scanToPair(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const result = await scanBarcode.startScanForResult(context);
      await this.pairFromScanned(result.originalValue);
    } catch (e) {
      const be = e as BusinessError;
      if (be.code === 1000500002) {
        // user canceled the scan - routine, not an error
        return;
      }
      this.pairingToast(this.str($r('app.string.scan_failed'), `${be.message}`));
    }
  }

  // What a scan read: the pairing link the QR code carries (see
  // networking/PairingLink.ets) or, from an older build, the bare pairing
  // JSON. Also what a link that opened the app comes to (drainPairingLink).
  private async pairFromScanned(scanned: string): Promise<void> {
    this.requestQuiet.clear(); // the user asked to pair: nothing is held back from this
    const text: string = unwrapPairingLink(scanned);
    let pairingInfo: PairingInfo | null = null;
    try {
      pairingInfo = JSON.parse(text) as PairingInfo;
    } catch (e) {
      // not JSON - fall through to bare-key handling below
    }
    const scannedKey: string = pairingInfo !== null && typeof pairingInfo.PublicKey === 'string' ? pairingInfo.PublicKey : '';
    const publicKey = scannedKey.length > 0 ? scannedKey : text;
    if (publicKey.length === 0) {
      this.pairingToast(this.str($r('app.string.scan_empty')));
      return;
    }
    const address: string | undefined = pairingInfo !== null && typeof pairingInfo.Address === 'string' ? pairingInfo.Address : undefined;
    // Optional - codes from older builds carry no name.
    const sentName: string | undefined = pairingInfo !== null ? pairingInfo.Name : undefined;
    const scannedName: string | null = typeof sentName === 'string' ? normalizeDeviceName(sentName) : null;
    if (address === undefined) {
      this.pairingToast(this.str($r('app.string.scan_no_address'), this.peerLabel(publicKey, scannedName)));
      return;
    }
    const candidates = this.addressCandidatesFor(publicKey, address);
    this.pairingToast(this.str($r('app.string.scan_connecting'), candidates[0]));
    const dial = await this.connectToFirstReachable(candidates, TCP_PORT);
    this.pairingToast(this.pairingOutcomeMessage(dial));
  }

  // A scanner read another device's pairing QR code and opened ClipLink with
  // the link (EntryAbility queued it): show the pairing screen and start pairing,
  // as if the code had been scanned in the app. (Both devices still have to trust
  // each other - the code only says where to dial.) Waits for the device key,
  // like drainPendingShares; the call from the key's arrival picks it up.
  private async drainPairingLink(): Promise<void> {
    if (this.ownDeviceId.length === 0) return;
    const link: string | null = takePendingPairingLink();
    if (link === null) return;
    this.openPairing();
    try {
      await this.pairFromScanned(link);
    } catch (e) {
      this.pairingToast(this.str($r('app.string.scan_failed'), `${(e as BusinessError).message}`));
    }
  }

  // Manual counterpart to scanToPair, for when there's no QR to scan (e.g.
  // Windows has no camera) - type/paste an address directly. Accepts either
  // a bare IP or the full {PublicKey,Address} pairing JSON (only the
  // address is actually used either way; the peer's real identity comes
  // from the signature-verified handshake, not from anything typed here).
  async pairByAddress(): Promise<void> {
    if (this.pairingInProgress) return;
    this.requestQuiet.clear(); // the user asked to pair: nothing is held back from this
    // A pasted pairing link carries the JSON (see networking/PairingLink.ets).
    const raw = unwrapPairingLink(this.pairByAddressInput.trim()).trim();
    if (raw.length === 0) {
      promptAction.showToast({ message: $r('app.string.toast_address_empty') });
      return;
    }
    let address = raw;
    let pastedKey = '';
    try {
      const parsed = JSON.parse(raw) as PairingInfo;
      if (typeof parsed.Address === 'string' && parsed.Address.length > 0) {
        address = parsed.Address;
      }
      if (typeof parsed.PublicKey === 'string') {
        pastedKey = parsed.PublicKey;
      }
    } catch (e) {
      // not JSON - treat the raw input as a bare address
    }
    this.pairingInProgress = true;
    try {
      // Same LAN-first ordering as scanToPair - pasted pairing text carries
      // the peer's advertised (often Tailscale) address too.
      const candidates = this.addressCandidatesFor(pastedKey, address);
      const result = await this.connectToFirstReachable(candidates, TCP_PORT);
      promptAction.showToast({ message: this.pairingOutcomeMessage(result), duration: 3500 });
    } finally {
      this.pairingInProgress = false;
    }
  }

  // See pairingScreen's "Copy Pairing Info" button - setData needs no
  // permission (unlike getData/PasteButton), so this can run from a plain
  // onClick with no security-component dance.
  async copyPairingPayload(): Promise<void> {
    const payload: string = this.myPairingPayload;
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, payload);
    await pasteboard.getSystemPasteboard().setData(data);
    this.noteOwnClipboardWrite([textPrint(payload)]);
  }

  // The pairing link (what the QR encodes) through the system share sheet:
  // opened on the other device it starts ClipLink's pairing, or the website.
  async sharePairingLink(): Promise<void> {
    if (this.myPairingPayload.length === 0) return;
    const ui: UIContext = this.getUIContext();
    try {
      const context = ui.getHostContext() as common.UIAbilityContext;
      await this.showShareSheet(context, { utd: 'general.plain-text', content: wrapPairingLink(this.myPairingPayload) });
    } catch (e) {
      try {
        ui.getPromptAction().showToast({ message: $r('app.string.toast_share_sheet_failed') });
      } catch (toastError) {
        // Nothing left to tell the user with.
      }
    }
  }

  // A Nearby row's Pair: the same trust-and-dial as a scanned QR's device.
  private pairWithNearby(deviceId: string): void {
    const beacon: PeerBeacon | undefined = this.receivedBeacons.find((b: PeerBeacon) => b.deviceId === deviceId);
    if (beacon !== undefined) void this.trustAndConnect(beacon);
  }

  private nearbyPeers(): NearbyPeer[] {
    return this.nearbyMemo.get(this.receivedBeacons, this.trustedDevices, this.blockedDevices, this.ownDeviceId);
  }

  // After this app writes to the clipboard, the clipboard holds OUR data -
  // so it must not be flagged as a new copy to send, and any earlier "new
  // copy" hint now points at content that's been overwritten. `prints`: what
  // was written (storage/ContentPrint.ets), so a Paste tap or the next
  // capture knows it for ClipLink's own - it used to come back as a new copy
  // of this device's, and every device then showed it twice.
  private noteOwnClipboardWrite(prints: string[]): void {
    const lastWrite: LastWrite = this.watcher.noteOwnWrite(prints);
    const context = getContext(this) as common.UIAbilityContext;
    if (lastWrite.count >= 0) void this.deviceSettings.setLastSeenClipCount(context, lastWrite.count);
    void this.deviceSettings.setLastWrite(context, JSON.stringify(lastWrite));
    this.pendingChange = false;
  }

  // A capture was dealt with - sent, or found to be what everyone has already:
  // its content is what ClipLink believes is on the clipboard now.
  private noteCapture(prints: string[]): void {
    const lastWrite: LastWrite = this.watcher.noteCapture(prints);
    void this.deviceSettings.setLastWrite(getContext(this) as common.UIAbilityContext, JSON.stringify(lastWrite));
  }

  private markClipboardSeen(): void {
    const count: number = this.watcher.markSeen();
    if (count >= 0) {
      void this.deviceSettings.setLastSeenClipCount(getContext(this) as common.UIAbilityContext, count);
    }
  }

  // The button beside Paste: the system file picker, then what was picked syncs like
  // a share (ShareIntake's copyIn rules, Index's syncShared, which says what was
  // skipped) - without touching this device's clipboard. A cancelled picker says
  // nothing.
  private async pickAndSyncFiles(): Promise<void> {
    if (!this.privacyAgreed) return;
    const context = getContext(this) as common.UIAbilityContext;
    let uris: string[] = [];
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 100; // as for a share (module.json5), the history cap
      uris = await new picker.DocumentViewPicker(context).select(options);
    } catch (e) {
      this.log(`file picker: ${JSON.stringify(e)}`);
      return;
    }
    if (uris.length === 0) return;
    enqueueShares(await intakePicked(context, uris));
    await this.drainPendingShares();
  }

  async onPasteButtonClick(result: PasteButtonOnClickResult) {
    // Paste is on screen a moment before the first-launch sheet rises over it.
    if (!this.privacyAgreed) return;
    if (result !== PasteButtonOnClickResult.SUCCESS) {
      return; // the system did not grant the read: nothing was read, so nothing to say
    }
    await this.syncClipboard('manual');
  }

  // Reads the clipboard and syncs it: the PasteButton's tap ('manual'), or -
  // with READ_PASTEBOARD - ClipLink coming forward ('auto', captureOnOpen).
  // With the clipboard to itself: no received item is written to it from the
  // read until what was read is recorded (see SyncManager.withClipboard).
  // False when the clipboard could not be read at all.
  private syncClipboard(mode: CaptureMode): Promise<boolean> {
    const syncManager: SyncManager | null = this.syncManager;
    if (syncManager === null) return this.captureNow(mode);
    return syncManager.withClipboard(() => this.captureNow(mode));
  }

  // syncClipboard's work, for a caller that holds the clipboard already. What
  // is news follows design/sync-dedupe-spec.md rule 1 (ContentPrint's
  // classifyOwnWrite and classifyRead): ClipLink's own write, what it last
  // wrote or sent, and what the newest item holds already are not sent again
  // - nothing is said, and nothing moves in the list. A deliberate re-copy of
  // an older item does go out.
  private async captureNow(mode: CaptureMode): Promise<boolean> {
    const context = getContext(this) as common.UIAbilityContext;
    // Before anything is read: still ClipLink's own write, by the change count.
    if (this.watcher.holdsOwnWrite()) {
      const held: ClipboardEntry[] = (await this.syncManager?.getHistory()) ?? [];
      // Compared by content: the pictures' keys off the UI thread first.
      await primeContentKeys(held);
      if (classifyOwnWrite(mode, this.watcher.getLastWrite(), historyKeys(held)) === 'already') {
        this.markClipboardSeen();
        this.pendingChange = false;
        return true;
      }
    }
    const change = await this.watcher.readCurrentClipboard(context);
    if (change.failed === true) {
      // Not read at all: left unseen, so it can be read again.
      this.log(`paste not synced: ${change.detail}`);
      return false;
    }
    this.markClipboardSeen();
    this.pendingChange = false;
    if (change.type === 'unsupported') {
      // Not something ClipLink syncs (or a file it refused): no toast, the
      // Activity log has why.
      this.log(`paste not synced: ${change.refused !== undefined ? change.refused : change.detail}`);
      return true;
    }
    // Read after the clipboard: an item may have arrived during the read.
    const history: ClipboardEntry[] = (await this.syncManager?.getHistory()) ?? [];
    await primeContentKeys(history);
    const verdict: CaptureVerdict = classifyRead(mode, change.prints, change.hash, this.watcher.getLastWrite(),
      historyKeys(history), newestKeys(history, 1));
    if (verdict === 'already') {
      if (change.path !== undefined) removeQuietly(change.path);
      this.noteCapture(change.prints);
      return true;
    }

    // "file" is different from text/image: the signed entry only ever
    // carries a small FilePayload descriptor (see storage/FilePayload.ets),
    // never the bytes themselves - those get cached into FileStore first
    // (so a file_request from a peer, or fulfilling our own pending entry,
    // can find them) and streamed separately by SyncManager.broadcastEntry.
    let entryContent = change.content;
    if (change.type === 'file') {
      const fileStore = this.fileStore;
      const path: string = change.path ?? '';
      if (fileStore === null) {
        removeQuietly(path);
        return true;
      }
      // The watcher's cache copy moves in, already hashed (an empty file's
      // too: its hash is the known constant - see sha256File).
      if (!fileStore.adopt(path, change.hash)) {
        this.log('could not store the pasted file');
        return true;
      }
      const payload: FilePayload = { FileName: safeFileName(change.fileName, 'file'), FileHash: change.hash, FileSize: change.size ?? 0 };
      entryContent = JSON.stringify(payload);
    }

    // A paste that was read but couldn't be synced is logged (no toast), and
    // not recorded as dealt with: the next tap tries again.
    try {
      await this.recordLocalEntry(change.type, entryContent);
    } catch (e) {
      this.log(`could not sync the paste (${e})`);
      return true;
    }
    this.noteCapture(change.prints);

    // No toast: the new card at the top of Synced is the answer (and the
    // Devices tab says whether anything is connected).
    return true;
  }

  // Something this device originated - a PasteButton read, or something
  // shared to ClipLink: signed, sent to every connected peer, recorded, and
  // listed. A file's bytes must already be in FileStore under its hash.
  // batch: set when this entry goes out with others from one action (see
  // EntryBatch.ets); outside the signature, so added after signing.
  private async recordLocalEntry(type: string, content: string, batch: EntryBatch | null = null): Promise<void> {
    const identity = new DeviceIdentity();
    const myDeviceId = await identity.getPublicKeyBase64();
    const entry = await signEntry(identity, content, type, myDeviceId);
    if (batch !== null) entry.Batch = batch;
    await this.syncManager?.broadcastEntry(entry);
    await primeContentKeys([entry]);

    // broadcastEntry only sends to peers and records history - it never
    // touches syncedItems, which is what onEntryApplied (received-entry
    // path) populates. Without this, the device that actually captured
    // and sent something never saw it in its own Synced list at all -
    // only the receiving peer did. Any copy of the same item is dropped
    // first: a share synced while loadHistoryIntoList runs can already be
    // in the list, and a repeated ForEach key breaks the list.
    const item: SyncedItem = this.syncedItemFor(entry, false);
    this.syncedItems = [item, ...this.syncedItems.filter((i: SyncedItem) => i.id !== item.id)].slice(0, MAX_HISTORY_ITEMS);
  }

  // "Share to ClipLink": syncs what EntryAbility queued from the system
  // share panel (see share/ShareIntake.ets) exactly like a copy on this
  // device - files as 'file' entries, text as 'text' - without touching
  // this device's clipboard. Needs SyncManager, FileStore and ownDeviceId,
  // so it waits for all three: called when EntryAbility emits
  // SHARED_IN_EVENT, and once from aboutToAppear when they're ready. One
  // drain at a time; shares that land meanwhile are picked up by its loop.
  private async drainPendingShares(): Promise<void> {
    if (this.sharesDraining || this.syncManager === null || this.fileStore === null || this.ownDeviceId.length === 0) {
      return;
    }
    this.sharesDraining = true;
    try {
      let batch: SharedIn[] = takePendingShares();
      while (batch.length > 0) {
        await this.syncShared(batch);
        batch = takePendingShares();
      }
    } finally {
      this.sharesDraining = false;
    }
  }

  private async syncShared(batch: SharedIn[]): Promise<void> {
    const fileStore = this.fileStore;
    if (fileStore === null) return;
    // An item the newest entries hold already (as many as this share has
    // items, from the history before it starts) is not signed again, and is
    // counted as shared: it is on the user's devices, which is what the share
    // was for. The same text copied and then shared went out twice. Twice in
    // one share goes out once.
    const sharing: number = batch.filter((s: SharedIn) => s.kind === 'text' || s.kind === 'file').length;
    const newest: Set<string> = newestKeys((await this.syncManager?.getHistory()) ?? [], sharing);
    const sent: Set<string> = new Set<string>();
    let files = 0;
    let texts = 0;
    let folders = 0;
    let unreadable = 0;
    let own = 0;
    // Two passes: everything is read in and checked for repeats first, so
    // the items that do go out know how many went out together (their Batch,
    // which lets a receiver put them on its clipboard as one).
    const outgoing: OutgoingItem[] = [];
    for (const shared of batch) {
      try {
        if (shared.kind === 'text' && shared.text !== undefined) {
          const print: string = textPrint(shared.text);
          if (!newest.has(print) && !sent.has(print)) {
            outgoing.push({ type: 'text', content: shared.text });
            sent.add(print);
          }
          texts++;
        } else if (shared.kind === 'file' && shared.path !== undefined) {
          // The cache copy moves into FileStore (hashed in chunks, never
          // held in memory whole), where file_request and the proactive
          // stream in broadcastEntry find it.
          const size: number = fs.statSync(shared.path).size;
          const hash: string = await fileStore.importFile(shared.path);
          const print: string | null = filePrint(hash);
          if (print === null || (!newest.has(print) && !sent.has(print))) {
            const payload: FilePayload = { FileName: shared.fileName ?? 'file', FileHash: hash, FileSize: size };
            outgoing.push({ type: 'file', content: JSON.stringify(payload) });
            if (print !== null) sent.add(print);
          }
          files++;
        } else if (shared.reason === 'folder') {
          folders++;
        } else if (shared.reason === 'own') {
          own++;
        } else {
          unreadable++;
        }
      } catch (e) {
        netLog(`share: could not sync a ${shared.kind}: ${JSON.stringify(e)}`);
        unreadable++;
        if (shared.path !== undefined) {
          try {
            fs.unlinkSync(shared.path);
          } catch (removeErr) {
            // moved into FileStore already, or never there
          }
        }
      }
    }
    const tags: (EntryBatch | null)[] = batchTags(outgoing.length, newBatchId(), MAX_HISTORY_ITEMS);
    for (let i = 0; i < outgoing.length; i++) {
      try {
        await this.recordLocalEntry(outgoing[i].type, outgoing[i].content, tags[i]);
      } catch (e) {
        netLog(`share: could not send a ${outgoing[i].type}: ${JSON.stringify(e)}`);
        if (outgoing[i].type === 'file') files--; else texts--;
        unreadable++;
      }
    }
    netLog(`share: files=${files} texts=${texts} folders=${folders} unreadable=${unreadable} own=${own}`);
    const count = this.syncManager?.connectionCount ?? 0;
    // The new cards are on screen (the Synced tab is shown, below), and the Devices
    // tab already says nobody is connected, so a plain success - connected or not -
    // needs no toast: only something skipped, or nothing shared, does.
    if (files + texts === 0 || folders + unreadable + own > 0) {
      promptAction.showToast({
        message: shareOutcomeMessage(getContext(this), files, texts, folders, unreadable, own, count),
        duration: 3000,
      });
    }
    // Show where it went, unless that would pull the user out of pairing.
    if (files + texts > 0 && !this.pairingOpen) {
      this.currentTabIndex = 0;
    }
  }

  // "Copy" only makes sense for text - for image/file it used to dump the
  // raw base64/JSON descriptor onto the clipboard as literal text, which
  // was never useful. Those two types get Share (and Save, for files)
  // instead (see shareItem/saveFileToDocuments below).
  copyItemContent(item: SyncedItem): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, item.content);
    pasteboard.getSystemPasteboard().setData(data)
      .then(() => { this.noteOwnClipboardWrite([textPrint(item.content)]); })
      .catch(() => { promptAction.showToast({ message: $r('app.string.toast_copy_failed') }); });
  }

  showSelectTextDialog(item: SyncedItem): void {
    const dialogController: CustomDialogController = new CustomDialogController({
      builder: SelectTextDialog({ content: item.content }),
      alignment: DialogAlignment.Bottom,
    });
    dialogController.open();
  }

  // Real system share sheet (@kit.ShareKit's systemShare), a normal API call
  // not gated behind a security component. Text goes as the record's content;
  // images get materialized to a temp file first since systemShare needs a
  // URI, not raw base64.
  // Hands a stored file to the system so the user can actually open it.
  // Two tiers, because neither alone covers everything:
  //   1. Preview Kit's openPreview - the real "view this file" surface on
  //      HarmonyOS NEXT (pdf/office/txt/html/av/images). canPreview tells
  //      us up front whether it will take the file.
  //   2. An implicit Want with ohos.want.action.viewData for anything
  //      Preview Kit declines, so a third-party handler can claim it.
  // The action is written as a literal on purpose: ACTION_VIEW_DATA only
  // exists on the DEPRECATED @ohos.ability.wantConstant; the modern
  // @ohos.app.ability.wantConstant.Action enum has just ACTION_SEND_TO_DATA.
  // FLAG_AUTH_READ_URI_PERMISSION is the only public way to lend another
  // app read access to a file in this sandbox - grantUriPermission is
  // system-api only.
  // Tapping any card opens the in-app preview - a file too (a PDF is shown, a
  // text file read, anything else gets a card with Open and Save). Handing the
  // file to another app is the title bar's Open.
  private activateItem(item: SyncedItem): void {
    this.openItemDetail(item);
  }

  // Whether the page is wide enough for a list beside its detail (see
  // SPLIT_MIN_WIDTH_VP). Read from windowWidthVp/windowHeightVp, which the
  // window's size listener keeps, so rotating or resizing re-lays the page out.
  isSplitLayout(): boolean {
    return this.contentWidthVp() >= SPLIT_MIN_WIDTH_VP && this.windowHeightVp > 0 &&
      this.windowHeightVp / this.windowWidthVp <= SPLIT_MAX_ASPECT;
  }

  // Whether the wide window's sidebar holds the tabs and the devices, in place
  // of the floating tab bar and the device chips (see ShellLayout).
  sidebarShown(): boolean {
    return sidebarShown(this.windowWidthVp);
  }

  // The width the pages have beside the sidebar (the whole window without it).
  contentWidthVp(): number {
    return contentWidthVp(this.windowWidthVp);
  }

  // The room every page leaves at the bottom for the navigation: the floating
  // tab pill's, or a little air when the sidebar has replaced it. Constant
  // within a layout, so no content offset animates.
  tabPillClearance(): number {
    return bottomNavClearance(this.sidebarShown());
  }

  // The Synced list's: the same plus the paste dock above it.
  syncedBottomClearance(): number {
    return syncedBottomClearance(this.sidebarShown());
  }

  // How far the divider of a split can be dragged: neither pane narrower than
  // SPLIT_PANE_MIN_VP.
  splitPaneRange(): NavBarWidthRangeOptions {
    return { minWidth: SPLIT_PANE_MIN_VP, maxWidth: Math.max(SPLIT_PANE_MIN_VP, this.contentWidthVp() - SPLIT_PANE_MIN_VP) };
  }

  // The Synced grid's columns: two on a phone, and on anything wider as many
  // as fit at SYNCED_GRID_TRACK_VP each in the pane the grid is in (measured,
  // so it follows a divider being dragged or the window being resized), shared
  // out evenly. (The OS's repeat(auto-fill, track) form of columnsTemplate
  // also counts columns by width, but leaves the remainder empty at the edge.)
  // The cards' WaterFlow section is laid out in this many (see
  // syncedFlowSections).
  syncedGridColumnCount(): number {
    if (this.syncedPaneWidthVp < SPLIT_MIN_WIDTH_VP) return 2;
    return Math.max(2, Math.min(8, Math.floor((this.syncedPaneWidthVp - 32 + 10) / (SYNCED_GRID_TRACK_VP + 10))));
  }

  // How many columns the Me page's sections go in: one on a phone, two at
  // medium widths, three on a wide window.
  meColumns(): number {
    if (this.contentWidthVp() < 600) return 1;
    return this.contentWidthVp() < 1100 ? 2 : 3;
  }

  meColumnsTemplate(): string {
    return Array<string>(this.meColumns()).fill('1fr').join(' ');
  }

  // The width, in vp, of one pane of a split, as a fraction of the window.
  splitPaneWidthVp(fraction: number): number {
    const width: number = this.contentWidthVp();
    return Math.round(Math.max(SPLIT_PANE_MIN_VP, Math.min(width - SPLIT_PANE_MIN_VP, width * fraction)));
  }

  // The preview's item as a list of one (or none), for syncedPreviewPane.
  previewItems(): SyncedItem[] {
    const item: SyncedItem | undefined = this.previewItem();
    return item === undefined ? [] : [item];
  }

  // What makes the preview a different one: the item, and for a file whether
  // its bytes are here yet - the pane is built again when they arrive.
  previewKey(item: SyncedItem): string {
    if (item.type !== 'file') return item.id;
    return `${item.id}|${this.fileLocalPath(item) !== ''}|${this.isArriving(item)}`;
  }

  // The item the split layout's preview shows: the selected one if it is
  // still there, else the newest.
  previewItem(): SyncedItem | undefined {
    const shown: SyncedItem[] = this.filteredSyncedItems();
    const selected: SyncedItem | undefined = shown.find((i: SyncedItem) => i.id === this.selectedItemId);
    return selected !== undefined ? selected : shown[0];
  }

  // The outline that marks the card whose item the split's preview shows.
  // Every card in the split carries the same 2vp border and only its colour
  // changes (transparent when it is not the selected one): a border that came
  // and went would resize the card, and the grid would lay its cards out again
  // in a different order each time one was tapped.
  cardSelectBorder(itemId: string): BorderOptions {
    if (!this.isSplitLayout()) return { width: 0 };
    const selected: boolean = this.previewItem()?.id === itemId;
    const color: ResourceColor = selected ? this.accent() : Color.Transparent;
    return { width: 2, color: color };
  }

  async openFileWithSystem(item: SyncedItem): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    const fileStore = this.fileStore;
    if (fileStore === null) {
      promptAction.showToast({ message: $r('app.string.toast_file_store_not_ready') });
      return;
    }
    let fileName: string;
    let uri: string | null;
    if (item.type === 'image') {
      // A picture's bytes are in the item itself: written to a cache file under
      // the name Save would suggest, then opened like any file.
      const picture: PictureFile | null = this.pictureFileOf(item);
      if (picture === null) {
        promptAction.showToast({ message: this.str($r('app.string.toast_open_file_failed'), -1) });
        return;
      }
      fileName = picture.name;
      uri = this.writePictureToCache(context, item.id, picture);
    } else {
      let payload: FilePayload;
      try {
        payload = JSON.parse(item.content) as FilePayload;
      } catch (e) {
        return; // not a file entry: nothing to open
      }
      if (!fileStore.exists(payload.FileHash)) {
        promptAction.showToast({ message: $r('app.string.toast_file_not_downloaded') });
        return;
      }
      fileName = safeFileName(payload.FileName, 'file');
      // The copy under its real name, not the stored file named by its hash:
      // that is what the previewer or the other app shows and opens by.
      uri = await this.namedFileUri(payload);
    }
    if (uri === null) {
      promptAction.showToast({ message: this.str($r('app.string.toast_open_file_failed'), -1) });
      return;
    }
    const mime: string = mimeTypeForFileName(fileName);

    if (canIUse('SystemCapability.FileManagement.FilePreview.Core')) {
      try {
        const previewable: boolean = await filePreview.canPreview(context, uri);
        if (previewable) {
          await filePreview.openPreview(context, { title: fileName, uri: uri, mimeType: mime });
          return;
        }
      } catch (e) {
        // fall through to the implicit Want
      }
    }

    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: uri,
      type: mime,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION | wantConstant.Flags.FLAG_START_WITHOUT_TIPS,
    };
    try {
      await context.startAbility(want);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === 16000019 || err.code === 16000001) {
        promptAction.showToast({ message: this.str($r('app.string.toast_no_app_to_open'), fileName) });
      } else {
        promptAction.showToast({ message: this.str($r('app.string.toast_open_file_failed'), err.code) });
      }
    }
  }

  async shareItem(item: SyncedItem): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      if (item.type === 'text') {
        // Text goes as text (the record's content), not as a file.
        await this.showShareSheet(context, { utd: 'general.plain-text', content: item.content });
        return;
      }
      let uri: string;
      let utd: string;
      if (item.type === 'image') {
        const path = `${context.cacheDir}/shared_image.png`;
        const bytes = base64Helper.decodeSync(item.content);
        const ab = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
        const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        try {
          fs.writeSync(file.fd, ab);
        } finally {
          fs.closeSync(file);
        }
        uri = fileUri.getUriFromPath(path);
        utd = 'general.png';
      } else {
        const fileStore = this.fileStore;
        if (fileStore === null) {
          promptAction.showToast({ message: $r('app.string.toast_file_store_not_ready') });
          return;
        }
        const payload = JSON.parse(item.content) as FilePayload;
        if (!fileStore.exists(payload.FileHash)) {
          promptAction.showToast({ message: $r('app.string.toast_file_not_downloaded') });
          return;
        }
        // The copy under its real name - shared as the stored file, it went out
        // named by its hash with no extension.
        const named: string | null = await this.namedFileUri(payload);
        if (named === null) {
          promptAction.showToast({ message: $r('app.string.toast_share_sheet_failed') });
          return;
        }
        uri = named;
        utd = utdForFileName(safeFileName(payload.FileName, 'file'));
      }
      await this.showShareSheet(context, { utd, uri });
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.toast_share_sheet_failed') });
    }
  }

  private async showShareSheet(context: common.UIAbilityContext, record: systemShare.SharedRecord): Promise<void> {
    const sharedData = new systemShare.SharedData(record);
    const controller = new systemShare.ShareController(sharedData);
    await controller.show(context, { previewMode: systemShare.SharePreviewMode.DETAIL });
  }

  // Files aren't media-library content, so this goes through
  // DocumentViewPicker.save() - a normal system file-save picker, not gated
  // behind a security component - confirmed against @ohos.file.picker.d.ts
  // rather than assumed.
  async saveFileToDocuments(item: SyncedItem): Promise<void> {
    if (item.type === 'image') {
      await this.savePictureToDocuments(item);
      return;
    }
    const fileStore = this.fileStore;
    if (fileStore === null) {
      promptAction.showToast({ message: $r('app.string.toast_file_store_not_ready') });
      return;
    }
    try {
      const payload = JSON.parse(item.content) as FilePayload;
      if (!fileStore.exists(payload.FileHash)) {
        promptAction.showToast({ message: $r('app.string.toast_file_not_downloaded') });
        return;
      }
      const context = getContext(this) as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: Array<string> = await documentPicker.save({ newFileNames: [safeFileName(payload.FileName, 'file')] });
      if (uris.length === 0) return; // user canceled the picker

      await fileStore.saveCopyTo(payload.FileHash, uris[0]);
      // No toast: the file went through the system's picker.
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.toast_save_file_failed') });
    }
  }

  // A picture item saved as a file, through the same document picker as a
  // file (not to the gallery). The picker suggests the picture's original name
  // when the copy had one, and otherwise one built from where and when it was
  // copied (a screenshot never had a name), always with the extension of what
  // the bytes really are (see pictureFileOf).
  private async savePictureToDocuments(item: SyncedItem): Promise<void> {
    const picture: PictureFile | null = this.pictureFileOf(item);
    if (picture === null) {
      promptAction.showToast({ message: $r('app.string.toast_save_file_failed') });
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: Array<string> = await documentPicker.save({ newFileNames: [picture.name] });
      if (uris.length === 0) return; // user canceled the picker
      const destFile = fs.openSync(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(destFile.fd, picture.bytes);
      } finally {
        fs.closeSync(destFile);
      }
      // No toast: the file went through the system's picker.
    } catch (e) {
      promptAction.showToast({ message: $r('app.string.toast_save_file_failed') });
    }
  }

  // A picture item's bytes and the file name to give them: the picture's
  // original name when its entry carries a usable one, else "Image from
  // <device> <date> <time>" in the current language, either way with
  // .png, .jpg, .gif or .webp from the bytes (see storage/PictureNames.ets).
  // null when the item's content is not a picture.
  private pictureFileOf(item: SyncedItem): PictureFile | null {
    try {
      const decoded: Uint8Array = base64Helper.decodeSync(item.content);
      if (decoded.byteLength === 0) return null;
      const bytes = decoded.buffer.slice(decoded.byteOffset, decoded.byteOffset + decoded.byteLength) as ArrayBuffer;
      const when: Date = new Date(item.stamp);
      const pad = (n: number): string => (n < 10 ? '0' : '') + n;
      const stamp: string = isNaN(when.getTime()) ? item.time.replace(':', '.')
        : `${when.getFullYear()}-${pad(when.getMonth() + 1)}-${pad(when.getDate())} ${pad(when.getHours())}.${pad(when.getMinutes())}`;
      const base: string = this.str($r('app.string.image_save_name'), this.sourceLabelFor(item.deviceId), stamp);
      return { name: pictureFileName(item.pictureName, decoded, base), bytes: bytes };
    } catch (e) {
      return null;
    }
  }

  // Writes a picture to the cache under its name and returns its file URI, for
  // the previewer or another app to open. null if it could not be written.
  // Each item gets a folder of its own (see pictureCacheFolder), so another
  // picture with the same name never overwrites a file that is still open.
  // Folders from pictures opened more than an hour ago are removed on the way,
  // so the copies do not pile up; the one being written is kept whatever its age.
  private writePictureToCache(context: common.UIAbilityContext, itemKey: string, picture: PictureFile): string | null {
    try {
      const root = `${context.cacheDir}/opened`;
      if (!fs.accessSync(root)) fs.mkdirSync(root);
      const folder: string = pictureCacheFolder(itemKey);
      this.removeOldOpenedPictures(root, folder);
      const dir = `${root}/${folder}`;
      if (!fs.accessSync(dir)) fs.mkdirSync(dir);
      const path = `${dir}/${picture.name}`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, picture.bytes);
      } finally {
        fs.closeSync(file);
      }
      return fileUri.getUriFromPath(path);
    } catch (e) {
      return null;
    }
  }

  // Removes what the "opened" folder holds from more than an hour ago except
  // the folder `keep`: older pictures' folders, and the loose files earlier
  // builds wrote straight into it. Anything that cannot be removed now is left
  // for the next time (or for the system, which may clear the cache).
  private removeOldOpenedPictures(root: string, keep: string): void {
    const cutoff: number = Date.now() / 1000 - 60 * 60;
    let names: string[] = [];
    try {
      names = fs.listFileSync(root);
    } catch (e) {
      return;
    }
    for (const name of names) {
      if (name === keep) continue;
      const path: string = `${root}/${name}`;
      try {
        const stat = fs.statSync(path);
        if (stat.mtime > cutoff) continue;
        if (stat.isDirectory()) fs.rmdirSync(path);
        else fs.unlinkSync(path);
      } catch (e) {
        // Left for the next time.
      }
    }
  }

  // Tapping (not long-pressing) a card zooms it into a full-screen detail
  // view (see openItemDetail).
  // Only meaningful for 'file' entries - a real 'image' entry already
  // carries its bytes inline as base64 (see itemDetailView/syncedItemCard).
  // Returns a file:// URI ArkUI's Image can load directly (same
  // fileUri.getUriFromPath pattern shareItem/saveFileToDocuments already
  // use), or null if this isn't an image file, or its bytes haven't
  // finished downloading yet (nothing to preview until they have). An empty
  // file is never a picture, whatever its name: it opens with the system.
  private imagePreviewUri(item: SyncedItem): string | null {
    const path: string | null = this.imageFilePath(item);
    if (path === null) return null;
    try {
      return fileUri.getUriFromPath(path);
    } catch (e) {
      return null;
    }
  }

  // The sandbox path of an image file's stored bytes (what imagePreviewUri
  // makes a URI of), or null under the same conditions.
  private imageFilePath(item: SyncedItem): string | null {
    if (item.type !== 'file') return null;
    try {
      const payload = JSON.parse(item.content) as FilePayload;
      // The name as it's shown and saved (see dragDataFor), so the preview
      // agrees with the extension the user sees.
      if (!isImageFileName(safeFileName(payload.FileName, 'file')) || payload.FileSize === 0) return null;
      const fileStore = this.fileStore;
      if (fileStore === null || !fileStore.exists(payload.FileHash)) return null;
      return fileStore.getPath(payload.FileHash);
    } catch (e) {
      return null;
    }
  }

  // Width over height of a picture, read from its header - not from the
  // decoded image - so the preview places the picture (see
  // detailPicturePlace and pictureFlight) before it decodes. 1 when it can't
  // be told. Kept per item.
  private pictureRatios: Map<string, number> = new Map<string, number>();

  private pictureRatio(item: SyncedItem): number {
    const known: number | undefined = this.pictureRatios.get(item.id);
    if (known !== undefined) return known;
    let width: number = 0;
    let height: number = 0;
    try {
      if (item.type === 'image') {
        // A PNG says its size in the first 24 bytes (32 characters of Base64).
        const head: Uint8Array = base64Helper.decodeSync(item.content.substring(0, 32));
        if (head.length >= 24 && head[1] === 0x50 && head[2] === 0x4E && head[3] === 0x47) {
          width = head[16] * 16777216 + head[17] * 65536 + head[18] * 256 + head[19];
          height = head[20] * 16777216 + head[21] * 65536 + head[22] * 256 + head[23];
        } else {
          const source: imageKit.ImageSource = imageKit.createImageSource(base64Helper.decodeSync(item.content).buffer as ArrayBuffer);
          const info: imageKit.ImageInfo = source.getImageInfoSync();
          width = info.size.width;
          height = info.size.height;
          source.release();
        }
      } else {
        const path: string | null = this.imageFilePath(item);
        if (path !== null) {
          const source: imageKit.ImageSource = imageKit.createImageSource(path);
          const info: imageKit.ImageInfo = source.getImageInfoSync();
          width = info.size.width;
          height = info.size.height;
          source.release();
        }
      }
    } catch (e) {
      // unreadable header - the square below
    }
    if (width <= 0 || height <= 0) return 1;
    const ratio: number = width / height;
    this.pictureRatios.set(item.id, ratio);
    return ratio;
  }

  // The Synced list's ForEach key: the item's id (see SyncedItem.id), marked
  // once an image file's bytes are here to preview. A same-keyed card is
  // reused as it was, so a file listed before its bytes arrived (from
  // history, while a peer's history batch was still fetching them) would
  // otherwise keep its plain chip after they did.
  // A file that is arriving is keyed apart too (see isArriving): its card
  // has the transfer bar in place of the footer, and becomes the normal card
  // once its bar has faded out. Not a picture card until then, either.
  private syncedItemKey(item: SyncedItem): string {
    if (this.isArriving(item)) return `${item.id}#arriving`;
    return this.imagePreviewUri(item) !== null ? `${item.id}#preview` : item.id;
  }

  // A file item's hash in lowercase, as the transfers are kept by, or ''.
  private fileHashKey(item: SyncedItem): string {
    if (item.type !== 'file') return '';
    const hash: string | undefined = this.filePayloadOf(item)?.FileHash;
    return typeof hash === 'string' ? hash.toLowerCase() : '';
  }

  // The bar of a file whose bytes are arriving, or undefined.
  private transferStateOf(item: SyncedItem): TransferState | undefined {
    const fileHash: string = this.fileHashKey(item);
    return fileHash === '' ? undefined : this.transfers.get(fileHash);
  }

  // Whether a file's card shows its transfer bar: its bytes are on their way
  // (or failed to come), or they have just been stored and the full bar is
  // fading out (see finishArrival). A bar left over from a failure for bytes
  // that got here another way (copied on this device, say) does not count.
  private isArriving(item: SyncedItem): boolean {
    if (this.transfers.size === 0) return false;
    const state: TransferState | undefined = this.transferStateOf(item);
    if (state === undefined) return false;
    // A bar only for a big file (see BAR_MIN_BYTES); a size not known yet
    // counts as small until its card gives it.
    if ((state.phase === 'receiving' || state.phase === 'done') && state.total <= BAR_MIN_BYTES) return false;
    if (state.phase === 'done') return true;
    const fileHash: string = this.filePayloadOf(item)?.FileHash ?? '';
    return this.fileStore === null || !this.fileStore.exists(fileHash);
  }

  // One report from SyncManager (see onTransferProgress). Only the file's
  // TransferState changes, unless the file gets or loses its bar.
  private transferProgress(update: TransferUpdate): void {
    const now: number = Date.now();
    // Nobody is sending it and no card shows it (its item deleted, say, or a
    // stream begun before its entry was listed that failed): nothing would
    // ever finish the bar, so there is none. A card listed later gets its own
    // (see onEntryWaiting).
    if ((update.phase === 'waiting' || update.phase === 'stopped') && this.listedFileSize(update.fileHash) < 0) {
      this.transfers.delete(update.fileHash);
      return;
    }
    const state: TransferState | undefined = this.transfers.get(update.fileHash);
    if (state === undefined) {
      // Stored with no bar showing: nothing to finish.
      if (update.phase === 'done') return;
      const fresh: TransferState = new TransferState(this.listedFileSize(update.fileHash));
      fresh.update(update.phase, update.received, now, this.reduceMotion);
      this.transfers.set(update.fileHash, fresh);
      this.startTransferTicker();
      // A card listed already (an older item's bytes fetched again) gets its
      // bar now.
      if (this.listedFileSize(update.fileHash) >= 0) this.arrivalsChanged();
      return;
    }
    // Already finishing: a second report of the same storing changes nothing.
    if (state.phase === 'done') return;
    // Its size, once a card for it is listed (its stream can start before
    // its entry is checked and listed).
    if (state.total <= 0) {
      state.total = Math.max(0, this.listedFileSize(update.fileHash));
      // Known only now to be big enough for a bar: its card gets one.
      if (state.total > BAR_MIN_BYTES && update.phase !== 'done') this.arrivalsChanged();
    }
    state.update(update.phase, update.received, now, this.reduceMotion);
    if (update.phase === 'done') {
      this.finishArrival(update.fileHash, state);
    } else {
      this.startTransferTicker();
    }
  }

  // The FileSize of a listed file with this (lowercase) hash: 0 when its
  // entry gives none, -1 when no such file is listed.
  private listedFileSize(fileHash: string): number {
    for (const item of this.syncedItems) {
      if (this.fileHashKey(item) === fileHash) return Math.max(0, this.filePayloadOf(item)?.FileSize ?? 0);
    }
    return -1;
  }

  // The last byte is stored: the bar stays full a moment, fades out, and then
  // the card becomes the file's normal one (its key changes, see
  // syncedItemKey). With reduce motion on there is no wait, only the short
  // fade.
  private finishArrival(fileHash: string, state: TransferState): void {
    const holdMs: number = this.reduceMotion ? 0 : PROGRESS_INTERVAL_MS + DONE_HOLD_MS;
    const fadeMs: number = this.reduceMotion ? REDUCED_FADE_MS : FADE_MS;
    setTimeout(() => {
      if (this.transfers.get(fileHash) !== state) return;
      state.shown = 0;
      setTimeout(() => {
        if (this.transfers.get(fileHash) !== state) return;
        this.transfers.delete(fileHash);
        this.arrivalsChanged();
      }, fadeMs);
    }, holdMs);
  }

  // A file got or lost its bar: the list is assigned again (as onFileStored
  // does), so its card's key is worked out again and the card is drawn the
  // other way, and the opened item is told too (see fileDetailItems). Once at
  // a transfer's start and once at its end, never for progress.
  private arrivalsChanged(): void {
    this.arrivalsVersion++;
    this.syncedItems = this.syncedItems.slice();
  }

  // While any bar is receiving, it is looked at twice a second, so its speed
  // gives way to "Waiting" when no bytes come (no report comes then). The
  // timer stops once none is receiving.
  private startTransferTicker(): void {
    if (this.transferTickerId !== -1) return;
    this.transferTickerId = setInterval(() => {
      const now: number = Date.now();
      let receiving: boolean = false;
      this.transfers.forEach((state: TransferState) => {
        if (state.phase !== 'receiving') return;
        receiving = true;
        state.refresh(now, this.reduceMotion);
      });
      if (!receiving) this.stopTransferTicker();
    }, 500);
  }

  private stopTransferTicker(): void {
    if (this.transferTickerId === -1) return;
    clearInterval(this.transferTickerId);
    this.transferTickerId = -1;
  }

  // The opened file, through a ForEach of one that is built again when a
  // file gets or loses its bar (see arrivalsChanged): a builder keeps what it
  // first drew, so the opened item went on saying it was not downloaded after
  // its bytes came.
  private fileDetailItems(item: SyncedItem): SyncedItem[] {
    void this.arrivalsVersion;
    return [item];
  }

  private fileDetailKey(item: SyncedItem): string {
    return `${item.id}|${this.fileLocalPath(item) !== ''}|${this.isArriving(item)}`;
  }

  // 'image' entries only exist as in-memory base64 (see itemDetailView) -
  // dragging out to another app needs a real file:// URI, same as
  // shareItem's image branch, so materialize to a cache file first. Synchronous
  // because onDragStart itself is synchronous (it returns the drag preview
  // info directly, not a Promise) - fs's *Sync APIs are what make that
  // possible without restructuring the drag callback.
  private materializeDragImage(item: SyncedItem): string | null {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const path = `${context.cacheDir}/dragged_image.png`;
      const bytes = base64Helper.decodeSync(item.content);
      const ab = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, ab);
      } finally {
        fs.closeSync(file);
      }
      return fileUri.getUriFromPath(path);
    } catch (e) {
      return null;
    }
  }

  // A card is dragged out once its long press has opened its menu and the
  // finger then moves (the gesture in syncedItemCard and the grid cards). A
  // move while the menu is still opening waits for it to finish: then the
  // menu closes and the card goes to the finger, as other apps do.
  private menuDrag(item: SyncedItem, event: GestureEvent): void {
    // The list can hold empty slots (seen on the phone: length 1, [0]
    // undefined), so the first real finger is the one taken.
    const finger: FingerInfo | undefined = (event.fingerList ?? []).find((f: FingerInfo | undefined) => f !== undefined);
    const pointerId: number = finger !== undefined ? finger.id : 0;
    if (this.menuOpenKey === item.id) {
      this.startMenuDrag(item, pointerId);
    } else {
      this.menuDragPending = item;
      this.menuDragPointer = pointerId;
    }
  }

  private menuOpened(item: SyncedItem): void {
    this.menuOpenKey = item.id;
    const pending: SyncedItem | null = this.menuDragPending;
    if (pending !== null && pending.id === item.id) {
      this.menuDragPending = null;
      this.startMenuDrag(pending, this.menuDragPointer);
    }
  }

  // A menu has closed (a card's or a device row's). The card was solid while
  // it was open (see cardFillFor); it eases back to its see-through fill
  // rather than changing in the frame the menu's lifted picture goes.
  private menuClosed(): void {
    this.menuOpenKey = '';
    this.menuDragPending = null;
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseOut }, () => {
      this.menuCardKey = '';
      // (A finger still down when the menu opened lifted on the menu, not here.)
      this.pressedCardKey = '';
    });
  }

  // The drag itself, for the finger still down (pointerId): a picture of the
  // card follows it, carrying what dragDataFor makes of the item.
  private startMenuDrag(item: SyncedItem, pointerId: number): void {
    let preview: imageKit.PixelMap | undefined = undefined;
    try {
      // Taken before the menu goes, while the card is as it looks.
      preview = this.getUIContext().getComponentSnapshot().getSync(this.rowDomId(item.id));
    } catch (e) {
      netLog(`card drag: no picture of the card (${(e as BusinessError).message})`);
    }
    this.menuShownKey = '';
    const data: unifiedDataChannel.UnifiedData | null = this.dragDataFor(item);
    const dragInfo: dragController.DragInfo = { pointerId: pointerId };
    if (data !== null) dragInfo.data = data;
    const dragItem: DragItemInfo = { pixelMap: preview, extraInfo: item.preview };
    // executeDrag throws, rather than rejecting, when a drag is already under
    // way ("only one drag is allowed at the same time"), so both are caught.
    try {
      this.getUIContext().getDragController().executeDrag(dragItem, dragInfo)
        .catch((e: BusinessError) => { netLog(`card drag failed: ${e.code} ${e.message}`); });
    } catch (e) {
      netLog(`card drag not started: ${(e as BusinessError).code} ${(e as BusinessError).message}`);
    }
  }

  // Builds the UnifiedData payload a card's onDragStart hands to the
  // system so dropping it in another app (or another list position, once
  // reordering exists) carries real content - not just a picture of the
  // card. null means "nothing draggable yet" (e.g. a file entry whose
  // bytes haven't finished downloading), in which case onDragStart skips
  // setData and the drag simply carries no payload.
  private dragDataFor(item: SyncedItem): unifiedDataChannel.UnifiedData | null {
    if (item.type === 'text') {
      const text = new unifiedDataChannel.PlainText();
      text.textContent = item.content;
      return new unifiedDataChannel.UnifiedData(text);
    }
    if (item.type === 'image') {
      const uri = this.materializeDragImage(item);
      if (uri === null) return null;
      const image = new unifiedDataChannel.Image();
      image.imageUri = uri;
      return new unifiedDataChannel.UnifiedData(image);
    }
    if (item.type === 'file') {
      try {
        const payload = JSON.parse(item.content) as FilePayload;
        const fileStore = this.fileStore;
        if (fileStore === null || !fileStore.exists(payload.FileHash)) return null;
        const fileName: string = safeFileName(payload.FileName, 'file');
        // The copy under its real name, not the stored file named by its hash:
        // that is the name the app it is dropped into gives the file. One too
        // big to copy while the drag starts goes as the stored file this time,
        // and the copy is started for the next.
        let path: string | null = fileStore.namedCopySync(payload.FileHash, fileName);
        if (path === null) {
          void fileStore.namedCopy(payload.FileHash, fileName);
          path = fileStore.getPath(payload.FileHash);
        }
        const uri = fileUri.getUriFromPath(path);
        if (isImageFileName(fileName)) {
          const image = new unifiedDataChannel.Image();
          image.imageUri = uri;
          image.details = { name: fileName };
          return new unifiedDataChannel.UnifiedData(image);
        }
        const file = new unifiedDataChannel.File();
        file.uri = uri;
        file.details = { name: fileName };
        return new unifiedDataChannel.UnifiedData(file);
      } catch (e) {
        return null;
      }
    }
    return null;
  }

  openItemDetail(item: SyncedItem): void {
    this.resetZoom();
    // Set BEFORE the push, not inside animateTo like the old selectedItemId
    // assignment was - the 'itemDetail' NavDestination's builder (see
    // syncedPageMap) reads this synchronously the moment the push mounts
    // it, so it has to already be correct by then.
    this.selectedItemId = item.id;
    // In the split layout the preview is already on screen beside the cards:
    // selecting is all it takes.
    if (this.isSplitLayout()) return;
    // A card tapped while the last one is still closing (its page takes no
    // touches by then, see ZoomMorph.closing): that page goes at once.
    if (this.syncedNavStack.size() > 1) this.syncedNavStack.pop(false);
    this.zoomedItem = item;
    // The card zooms into the preview (see zoomFrame), pushed with its own
    // transition off: the zoom is the transition. The list behind blurs and
    // dims on the zoom's own curve, so the two arrive together.
    this.prepareZoom(this.itemZoom, 'item', this.cardDomId(item.id), SYNCED_PANE_DOM_ID,
      this.syncedPaneWidthVp, this.syncedPaneHeightVp, this.isPictureItem(item) ? this.pictureFlight(item) : null);
    this.syncedNavStack.pushPath({ name: 'itemDetail' }, false);
    this.openZoom(this.itemZoom, (shown: number) => { this.detailBackdrop = shown; });
  }

  // The reverse: the preview shrinks back onto its card while the list behind
  // comes back into focus, and goes once it is there. Pops only while the
  // preview is actually on the stack - a second back or a stale caller must
  // never pop 'syncedList' itself and leave the tab empty - but clears the
  // blur either way, so the list can never be left stuck behind it.
  closeItemDetail(): void {
    if (this.syncedNavStack.size() <= 1) {
      this.dropItemDetail();
      return;
    }
    // A second back while it closes: it is already on its way.
    if (this.itemZoom.closing) return;
    const item: SyncedItem | undefined = this.syncedItems.find(i => i.id === this.selectedItemId);
    // Back onto the card that shows it: its own, or - when the same content
    // came in again while it was open - the newer twin's, which is the one
    // the list draws (see foldTwins).
    const cardId: string = item !== undefined ? this.drawnTwinOf(item.id) : '';
    // The picture flies from where it is on screen, zoomed or not, so a zoomed
    // picture doesn't snap back to its fitted size first. Measured before the
    // zoom resets (the placed picture is hidden while it flies).
    const flight: PictureFlight | null = item !== undefined && this.isPictureItem(item) ? this.pictureFlight(item, cardId, true) : null;
    this.resetZoom();
    this.closeZoom(this.itemZoom, 'item', cardId.length > 0 ? this.cardDomId(cardId) : '', SYNCED_PANE_DOM_ID,
      this.syncedPaneWidthVp, this.syncedPaneHeightVp,
      flight,
      (shown: number) => { this.detailBackdrop = shown; },
      () => {
        if (this.syncedNavStack.size() > 1) this.syncedNavStack.pop(false);
        this.zoomedItem = null;
      });
  }

  // Closes the preview with no animation, for when nobody is watching (its tab
  // is off screen) or what it showed is gone. The list's blur goes with it, or
  // the list would come back still blurred.
  private dropItemDetail(): void {
    if (this.syncedNavStack.size() > 1) this.syncedNavStack.pop(false);
    this.detailBackdrop = 0;
    this.endZoom(this.itemZoom, 'item');
    this.zoomedItem = null;
  }

  // The id of the card the list draws for this item's content: its own, else
  // the first of its twins that has a card on screen. '' when none does.
  private drawnTwinOf(itemId: string): string {
    const ids: string[] = twinIds<SyncedItem>(this.syncedItems, itemId, syncedItemKey);
    const ordered: string[] = [itemId, ...ids.filter((id: string) => id !== itemId)];
    for (const id of ordered) {
      if (this.domRect(this.cardDomId(id), SYNCED_PANE_DOM_ID) !== null) return id;
    }
    return '';
  }

  // The item the preview shows: the open one, or while it closes the one it
  // was opened on, even if that has been deleted meanwhile (see zoomedItem).
  private detailItems(): SyncedItem[] {
    const live: SyncedItem[] = this.syncedItems.filter(i => i.id === this.selectedItemId);
    if (live.length > 0) return live;
    if (this.itemZoom.closing && this.zoomedItem !== null) return [this.zoomedItem];
    return [];
  }

  // Whether an item shows as a picture (a picture, or a file that is one).
  private isPictureItem(item: SyncedItem): boolean {
    return item.type === 'image' || this.imagePreviewUri(item) !== null;
  }

  private pictureSrc(item: SyncedItem): string {
    return item.type === 'image' ? `data:image/png;base64,${item.content}` : this.imagePreviewUri(item) as string;
  }

  // Where a picture flies from, and where to: its tile's picture, and the
  // preview's own place for it (detailPicturePlace). A picture's card is its tile in the "Files & media" strip, which crops it
  // to a square (ImageFit.Cover) as the flying picture does while its box is
  // square. The tile has no footer, so nothing is pictured but the picture.
  // zoomed: the preview end is the picture as zoomed now, not its fitted place.
  private pictureFlight(item: SyncedItem, cardItemId: string = item.id, zoomed: boolean = false): PictureFlight {
    const place: ZoomRect = this.detailPicturePlace(item);
    return new PictureFlight(this.cardPicDomId(cardItemId), this.cardPartDomId(cardItemId), this.pictureRatio(item),
      stripTileRadiusVp(this.sidebarShown()), zoomed ? this.zoomedPlace(place) : place);
  }

  // Where a placed picture is drawn with its zoom: scaled about its centre,
  // then moved by its offset.
  private zoomedPlace(place: ZoomRect): ZoomRect {
    const w: number = place.w * this.imageZoomScale;
    const h: number = place.h * this.imageZoomScale;
    return zoomRect(place.x + place.w / 2 + this.imageOffsetX - w / 2, place.y + place.h / 2 + this.imageOffsetY - h / 2, w, h);
  }

  // Where the one-column preview draws a picture (see picturePlace): between
  // its title bar and the tab pill, on the Synced page.
  private detailPicturePlace(item: SyncedItem): ZoomRect {
    return picturePlace(this.pictureRatio(item), this.syncedPaneWidthVp, this.syncedPaneHeightVp,
      this.detailContentTop(), this.bottomInsetVp + this.tabPillClearance());
  }

  // Where a full view's content starts: below the status bar and its title bar.
  private detailContentTop(): number {
    return this.topInsetVp + this.TITLE_BAR_HEIGHT + 8;
  }

  // Where a component is, by its id, on the page: in vp, from the top-left of
  // the component with id pageId. Null when either cannot be found.
  private domRect(id: string, pageId: string): ZoomRect | null {
    try {
      const ui: UIContext = this.getUIContext();
      const utils = ui.getComponentUtils();
      const info = utils.getRectangleById(id);
      const page = utils.getRectangleById(pageId);
      if (info.size.width <= 0 || info.size.height <= 0) return null;
      return zoomRect(ui.px2vp(info.windowOffset.x - page.windowOffset.x), ui.px2vp(info.windowOffset.y - page.windowOffset.y),
        ui.px2vp(info.size.width), ui.px2vp(info.size.height));
    } catch (e) {
      return null;
    }
  }

  // A picture of a component as it is on screen, or undefined.
  private shotOf(id: string): imageKit.PixelMap | undefined {
    try {
      return this.getUIContext().getComponentSnapshot().getSync(id);
    } catch (e) {
      return undefined;
    }
  }

  private setShot(key: string, shot: imageKit.PixelMap | undefined): void {
    const old: imageKit.PixelMap | undefined = this.zoomShots.get(key);
    // Let go a moment later, not now: the page that shows it may still be
    // drawn for a frame (a card tapped while the last one closes replaces its
    // shot in the same tap that takes its page away).
    if (old !== undefined && old !== shot) setTimeout(() => { void old.release(); }, 1000);
    if (shot === undefined) this.zoomShots.delete(key); else this.zoomShots.set(key, shot);
  }

  // Puts a zoom on the tapped card, before its full view is pushed: measures
  // the card and the page, and takes the card's picture of itself (without its
  // picture, which flies on its own). A card that cannot be measured opens
  // with no zoom - the full view is just there, as it is in the split.
  private prepareZoom(z: ZoomMorph, key: string, cardId: string, pageId: string, pageW: number, pageH: number,
    flight: PictureFlight | null): void {
    const card: ZoomRect | null = this.domRect(cardId, pageId);
    z.run++;
    z.closing = false;
    z.pageW = pageW;
    z.pageH = pageH;
    z.contentTop = this.detailContentTop();
    z.vanish = false;
    if (card === null || pageW <= 0 || pageH <= 0) {
      this.setShot(key, undefined);
      this.setShot(`${key}Pic`, undefined);
      z.flying = false;
      z.p = 1;
      z.fade = 1;
      z.cover = 0;
      z.moving = false;
      z.shown = 1;
      z.active = false;
      z.snapVersion++;
      return;
    }
    z.card = card;
    // A picture card's picture of itself is its footer only: the picture is
    // the one flying, and a second, smaller copy of it growing under it and
    // fading is just what it must not look like.
    const partId: string = flight !== null ? flight.partId : cardId;
    const part: ZoomRect | null = flight !== null ? this.domRect(partId, pageId) : card;
    z.part = part !== null ? zoomRect(part.x - card.x, part.y - card.y, part.w, part.h) : zoomRect(0, 0, card.w, card.h);
    this.setShot(key, part !== null ? this.shotOf(partId) : undefined);
    z.flying = false;
    // The tapped card's own picture, never one kept from a zoom before it.
    this.setShot(`${key}Pic`, undefined);
    if (flight !== null) this.aimFlight(z, key, flight, pageId);
    z.moving = true;
    z.shown = 1;
    z.p = 0;
    z.fade = 0;
    z.cover = 1;
    z.active = true;
    z.snapVersion++;
  }

  // Where the picture flies between, measured now (the card may have moved
  // since the zoom opened).
  private aimFlight(z: ZoomMorph, key: string, flight: PictureFlight, pageId: string): void {
    const pic: ZoomRect | null = this.domRect(flight.picId, pageId);
    if (pic === null) {
      z.flying = false;
      return;
    }
    // The tile crops its picture to a square, as the flying picture does
    // while its box is square (see PictureFlight).
    z.picFrom = pic;
    z.picRadiusFrom = flight.radius;
    z.picTo = flight.place;
    if (!this.zoomShots.has(`${key}Pic`)) this.setShot(`${key}Pic`, this.shotOf(flight.picId));
    z.flying = true;
  }

  // Opens a zoom prepared by prepareZoom: one frame at the card first, so the
  // full view is drawn where it starts, then the zoom on the preview's spring
  // with the full view's content fading in over the card's picture of itself.
  private openZoom(z: ZoomMorph, backdrop: (shown: number) => void): void {
    if (!z.active) {
      this.getUIContext().animateTo(this.detailMotion(), () => { backdrop(1); });
      return;
    }
    const run: number = z.run;
    setTimeout(() => {
      // Gone back already, or another card tapped: that one runs instead.
      if (z.run !== run) return;
      const motion: AnimateParam = this.detailMotion();
      // The picture lands: the preview's own takes over from the flying one.
      motion.onFinish = () => {
        if (z.run !== run) return;
        z.flying = false;
        z.moving = false;
      };
      this.getUIContext().animateTo(motion, () => {
        z.p = 1;
        backdrop(1);
      });
      // The card's text goes first, the view's comes in after it (see
      // ZoomMorph.fade).
      const slow: number = ZOOM_TEST_SLOW;
      this.getUIContext().animateTo({ duration: 110 * slow, curve: Curve.Sharp }, () => { z.cover = 0; });
      this.getUIContext().animateTo({ duration: 170 * slow, delay: 70 * slow, curve: Curve.Sharp }, () => { z.fade = 1; });
    }, 24);
  }

  // Closes a zoom: the full view shrinks back onto its card, its content
  // fading out near the end so the card's picture of itself is what lands,
  // then gone() takes the page away. A card that is gone (or was never
  // measured) has nowhere to go back to: the full view shrinks toward the
  // middle and fades instead.
  private closeZoom(z: ZoomMorph, key: string, cardId: string, pageId: string, pageW: number, pageH: number,
    flight: PictureFlight | null, backdrop: (shown: number) => void, gone: () => void): void {
    const card: ZoomRect | null = cardId.length > 0 ? this.domRect(cardId, pageId) : null;
    z.run++;
    const run: number = z.run;
    z.closing = true;
    // From the page as it is now (the window may have been resized while it
    // was open), in vp again for the way down.
    if (pageW > 0 && pageH > 0) {
      z.pageW = pageW;
      z.pageH = pageH;
    }
    z.contentTop = this.detailContentTop();
    z.moving = true;
    z.shown = 1;
    if (card !== null && z.active) {
      z.card = card;
      z.vanish = false;
      // The card's picture of itself taken again, now: it may not be the card
      // the zoom opened from (a newer twin, or another item chosen in the split
      // while the window was wide), and it is what the close lands as.
      const partId: string = flight !== null ? flight.partId : cardId;
      const part: ZoomRect | null = flight !== null ? this.domRect(partId, pageId) : card;
      z.part = part !== null ? zoomRect(part.x - card.x, part.y - card.y, part.w, part.h) : zoomRect(0, 0, card.w, card.h);
      this.setShot(key, part !== null ? this.shotOf(partId) : undefined);
      this.setShot(`${key}Pic`, undefined);
      if (flight !== null) this.aimFlight(z, key, flight, pageId); else z.flying = false;
      z.snapVersion++;
    } else {
      z.card = zoomRect(z.pageW * 0.3, z.pageH * 0.35, z.pageW * 0.4, z.pageH * 0.3);
      z.vanish = true;
      z.flying = false;
      z.active = true;
    }
    const motion: AnimateParam = this.detailMotion();
    motion.onFinish = () => {
      // Only if this close ran to the end: a card tapped meanwhile has
      // opened a zoom of its own.
      if (z.run !== run) return;
      gone();
      this.endZoom(z, key);
    };
    this.getUIContext().animateTo(motion, () => {
      z.p = 0;
      backdrop(0);
    });
    // The reverse of the open: the view's content goes, then the card's
    // picture of itself comes back for it to land as.
    const slow: number = ZOOM_TEST_SLOW;
    this.getUIContext().animateTo({ duration: 110 * slow, curve: Curve.Sharp }, () => { z.fade = 0; });
    this.getUIContext().animateTo({ duration: 140 * slow, delay: 80 * slow, curve: Curve.Sharp }, () => { z.cover = 1; });
  }

  // The list was scrolled while a zoom closes over it: the card is no longer
  // where the zoom is heading, so it fades out where it is instead of landing
  // on whatever card has moved into that spot.
  private abandonClose(z: ZoomMorph, key: string, gone: () => void): void {
    if (!z.closing) return;
    z.run++;
    const run: number = z.run;
    this.getUIContext().animateTo({
      duration: 120,
      curve: Curve.Sharp,
      onFinish: () => {
        if (z.run !== run) return;
        gone();
        this.endZoom(z, key);
        if (key === 'item') this.zoomedItem = null;
      },
    }, () => { z.shown = 0; });
  }

  private abandonItemClose(): void {
    this.abandonClose(this.itemZoom, 'item', () => { if (this.syncedNavStack.size() > 1) this.syncedNavStack.pop(false); });
  }

  private abandonDeviceClose(): void {
    this.abandonClose(this.deviceZoom, 'device', () => { this.popDeviceDetail(); });
  }

  // Puts a zoom back at rest, with its pictures let go.
  private endZoom(z: ZoomMorph, key: string): void {
    z.active = false;
    z.flying = false;
    z.vanish = false;
    z.p = 1;
    z.fade = 1;
    z.cover = 0;
    z.closing = false;
    z.moving = false;
    z.shown = 1;
    this.setShot(key, undefined);
    this.setShot(`${key}Pic`, undefined);
    z.snapVersion++;
  }

  // What the preview opens and closes on. With the system's reduce-animations
  // setting on, a short ease instead of the spring, like the other
  // reduce-motion paths here (showSynced, rowTransition); the list still
  // blurs and clears, just quickly.
  private detailMotion(): AnimateParam {
    if (ZOOM_TEST_SLOW > 1) return { duration: 400 * ZOOM_TEST_SLOW, curve: Curve.EaseInOut };
    if (this.reduceMotion) return { duration: 150, curve: Curve.EaseInOut };
    return { curve: curves.interpolatingSpring(0, 1, 328, 36) };
  }

  // Reads syncManager.isConnected() directly; connectedCount changing is
  // what re-runs this builder
  // for why: that used to only "live update" incidentally, as a side
  // effect of being called inside the same @Builder that also reads
  // connectedCount.
  // Connection, trust and pairing events, for `hdc shell hilog` (there is no
  // in-app activity log any more). Straight to hilog: this must never call
  // this.log(), which would recurse forever.
  private log(message: string): void {
    netLog(message);
  }

  // Opens the website in the browser. A failure (no browser) is only logged:
  // nothing to tell the user that they could act on.
  private openWebsite(): void {
    (getContext(this) as common.UIAbilityContext).openLink(WEBSITE_URL).catch((err: BusinessError) => {
      this.log(`Could not open ${WEBSITE_HOST}: ${err.code} ${err.message}`);
    });
  }

  // Just the ids, in display order: all the Devices list's ForEach needs to
  // know is which rows exist and where - what a row shows is read live.
  // Paired and blocked devices only: devices that are merely nearby are
  // listed on the Pair a device screen, where they get paired.
  private deviceRowIds(): string[] {
    return this.deviceRows()
      .filter((r: DeviceRow) => r.trusted || r.blocked)
      .map((r: DeviceRow) => r.deviceId);
  }

  // The current state of one device, read at the moment a card's attribute
  // expression runs, so that expression depends on the states deviceRows
  // reads (trustedDevices, receivedBeacons, ownDeviceId) and re-runs when
  // they change. connectedCount is read only for that: whether a device is
  // connected comes from syncManager, which isn't reactive, but its
  // callback bumps the count on every connect and drop. A row that has
  // already gone (the list is updated a moment after its card) reads as an
  // empty one rather than failing.
  private liveRow(deviceId: string): DeviceRow {
    void this.connectedCount;
    void this.linkChanges;
    const found: DeviceRow | undefined = this.deviceRows().find((r: DeviceRow) => r.deviceId === deviceId);
    if (found !== undefined) return found;
    return { deviceId, name: null, addresses: [], address: null, trusted: false, discovered: false, tcpPort: null, connected: false, waiting: false, blocked: false, connectedAddress: null };
  }

  private deviceRows(): DeviceRow[] {
    const rows = new Map<string, DeviceRow>();
    // Accumulates rather than overwrites - see DeviceRow.addresses.
    const addAddress = (row: DeviceRow, value: string | null | undefined): void => {
      if (value === null || value === undefined) return;
      const v: string = value.trim();
      if (v.length === 0) return;
      if (!row.addresses.includes(v)) row.addresses.push(v);
      if (row.address === null) row.address = v;
    };
    for (const t of this.trustedDevices) {
      const row: DeviceRow = {
        deviceId: t.publicKey,
        name: t.name !== undefined && t.name.length > 0 ? t.name : null,
        addresses: [],
        address: null,
        trusted: true,
        discovered: false,
        tcpPort: null,
        connected: this.syncManager?.isProven(t.publicKey) ?? false,
        waiting: (this.syncManager?.isConnected(t.publicKey) ?? false) && !(this.syncManager?.isProven(t.publicKey) ?? false),
        blocked: false,
        connectedAddress: null,
      };
      rows.set(t.publicKey, row);
    }
    for (const b of this.receivedBeacons) {
      if (b.deviceId === this.ownDeviceId) continue;
      let row = rows.get(b.deviceId);
      if (row === undefined) {
        row = {
          deviceId: b.deviceId,
          name: null,
          addresses: [],
          address: null,
          trusted: false,
          discovered: true,
          tcpPort: b.tcpPort,
          connected: this.syncManager?.isProven(b.deviceId) ?? false,
          waiting: false,
          blocked: false,
          connectedAddress: null,
        };
        rows.set(b.deviceId, row);
      }
      row.discovered = true;
      row.tcpPort = b.tcpPort;
      row.connected = this.syncManager?.isProven(b.deviceId) ?? false;
      row.waiting = row.trusted && (this.syncManager?.isConnected(b.deviceId) ?? false) && !row.connected;
      // A beacon is unsigned, so its name is only a fallback: it names an
      // untrusted device, or a trusted one with no stored name yet - never
      // overriding what the trust store got from a proven handshake.
      if (b.name !== null && row.name === null) row.name = b.name;
      // senderIp is where the packet really came from (the LAN address, so
      // it goes first); b.address is what the peer advertises for itself
      // (its Tailscale IP when configured).
      addAddress(row, b.senderIp);
      addAddress(row, b.address);
    }
    // The trust store's cached address (last pairing/connection address)
    // after the live ones - it may be the same as either, or older.
    for (const t of this.trustedDevices) {
      const row = rows.get(t.publicKey);
      if (row !== undefined) addAddress(row, t.address);
    }
    // The address the live link runs over - the one the card shows - only
    // while there is a link.
    for (const row of rows.values()) {
      row.connectedAddress = row.connected ? (this.connectionAddresses.get(row.deviceId) ?? row.address) : null;
    }
    // Blocked devices, listed even when silent: that is where they get
    // unblocked. A blocked device is never also a trusted one.
    for (const blocked of this.blockedDevices) {
      let row: DeviceRow | undefined = rows.get(blocked.deviceId);
      if (row === undefined) {
        row = {
          deviceId: blocked.deviceId,
          name: blocked.name !== undefined && blocked.name.length > 0 ? blocked.name : null,
          addresses: [],
          address: null,
          trusted: false,
          discovered: false,
          tcpPort: null,
          connected: false,
          waiting: false,
          blocked: true,
          connectedAddress: null,
        };
        rows.set(blocked.deviceId, row);
      }
      row.blocked = true;
      row.trusted = false;
      row.connected = false;
      row.connectedAddress = null;
      if (row.name === null && blocked.name !== undefined && blocked.name.length > 0) row.name = blocked.name;
    }
    return Array.from(rows.values()).sort(compareDeviceRows);
  }

  // One line under a device's name: its status, then the ONE address the live
  // connection runs over (only while there is one). Every address it is known
  // at is on its detail screen, a tap away.
  private deviceStatusLine(deviceId: string): string {
    const row: DeviceRow = this.liveRow(deviceId);
    const status: string = row.blocked ? this.str($r('app.string.devices_status_blocked'))
      : row.connected ? this.str($r('app.string.devices_status_connected'))
        : row.waiting ? this.str($r('app.string.devices_status_waiting'))
        : row.trusted ? this.str($r('app.string.devices_status_trusted'))
          : this.str($r('app.string.devices_status_discovered'));
    return row.connectedAddress !== null ? `${status} · ${row.connectedAddress}` : status;
  }

  // The three dots on a card and on its detail screen: block it (or unblock
  // it).
  private deviceMenuItems(deviceId: string): MenuElement[] {
    const blocked: boolean = this.liveRow(deviceId).blocked;
    const items: MenuElement[] = [];
    items.push({
      value: blocked ? $r('app.string.devices_unblock') : $r('app.string.devices_block'),
      icon: blocked ? $r('app.media.ic_menu_unblock') : $r('app.media.ic_menu_block'),
      action: () => {
        tapHaptic();
        if (blocked) {
          void this.unblockDevice(deviceId);
        } else {
          this.confirmBlockDevice(deviceId);
        }
      },
    });
    return items;
  }

  // deviceMenuItems as the menu a long press opens (bindContextMenu takes a
  // builder, bindMenu on the three dots takes the list itself).
  @Builder
  deviceContextMenu(deviceId: string) {
    Menu() {
      ForEach(this.deviceMenuItems(deviceId), (element: MenuElement, index: number) => {
        MenuItem({ content: element.value, startIcon: element.icon }).onClick(() => { element.action(); })
      }, (element: MenuElement, index: number) => `${index}`)
    }
  }

  // A device in full: every address it can be reached at, and the rest of what
  // is known about it. Pushed on the Devices tab's own stack like the item
  // preview is on Synced's, and closed the same way.
  openDeviceDetail(deviceId: string): void {
    // Set BEFORE the push: the destination's builder reads it the moment it mounts.
    this.openDeviceId = deviceId;
    // In the split the detail is already on screen: selecting is enough.
    if (this.isSplitLayout()) {
      // A device picked beside Pair a device: its detail takes the pane back.
      this.closePairing();
      return;
    }
    this.popDeviceDetail();
    // The same zoom as a Synced card's, with the device list behind blurred
    // and dimmed like the Synced list (see openItemDetail).
    this.prepareZoom(this.deviceZoom, 'device', this.deviceCardDomId(deviceId), DEVICES_PANE_DOM_ID,
      this.devicesPaneWidthVp, this.devicesPaneHeightVp, null);
    this.devicesNavStack.pushPath({ name: 'deviceDetail' }, false);
    this.openZoom(this.deviceZoom, (shown: number) => { this.deviceBackdrop = shown; });
  }

  closeDeviceDetail(): void {
    if (!this.deviceDetailShown()) {
      this.dropDeviceDetail();
      return;
    }
    if (this.deviceZoom.closing) return;
    this.closeZoom(this.deviceZoom, 'device', this.deviceCardDomId(this.openDeviceId), DEVICES_PANE_DOM_ID,
      this.devicesPaneWidthVp, this.devicesPaneHeightVp, null,
      (shown: number) => { this.deviceBackdrop = shown; },
      () => { this.popDeviceDetail(); });
  }

  // Whether the one-column Devices stack has a device's detail on top (it can
  // hold Pair a device instead).
  private deviceDetailShown(): boolean {
    const names: string[] = this.devicesNavStack.getAllPathName();
    return names.length > 0 && names[names.length - 1] === 'deviceDetail';
  }

  private popDeviceDetail(): void {
    if (this.deviceDetailShown()) this.devicesNavStack.pop(false);
  }

  private dropDeviceDetail(): void {
    this.popDeviceDetail();
    this.deviceBackdrop = 0;
    this.endZoom(this.deviceZoom, 'device');
  }

  private syncedItemFor(entry: ClipboardEntry, fromPeer: boolean, groupId: string = '', blockId: string = groupId): SyncedItem {
    return {
      id: entryKey(entry),
      type: entry.Type,
      preview: previewFor(entry),
      content: entry.Content,
      deviceId: entry.DeviceId,
      time: localTimeLabel(entry.Timestamp),
      fromPeer,
      groupId,
      blockId,
      stamp: canonicalTimestamp(entry.Timestamp),
      expected: 0,
      contentKey: contentKey(entry),
      pictureName: entryNameOf(entry),
    };
  }

  // New cards join the list: the list changes inside one animateTo, so the
  // cards around them slide into their new places instead of jumping, and the
  // new ones scale up from small (see rowTransition). Only a card that is
  // listed on screen animates (a stack member behind its front card has no
  // row), so ids of hidden members cost nothing.
  private showSynced(items: SyncedItem[], freshIds: string[]): void {
    for (const id of freshIds) {
      this.freshItems.add(id);
      setTimeout(() => { this.freshItems.delete(id); }, 2500);
    }
    if (this.reduceMotion) {
      this.getUIContext().animateTo({ duration: 120, curve: Curve.EaseInOut }, () => { this.syncedItems = items; });
    } else {
      this.getUIContext().animateTo({ curve: curves.springMotion(0.3, 0.85) }, () => { this.syncedItems = items; });
    }
  }

  // A stack that has just come in animates in (see rowTransition) for a moment.
  private noteFreshStack(frontId: string): void {
    this.freshStacks.add(frontId);
    setTimeout(() => { this.freshStacks.delete(frontId); }, 2500);
  }

  // ---- the device filter: Synced narrowed to one device ----

  // The devices Synced can be narrowed to, in a fixed order (see
  // DeviceSources.deviceSources), cached until the list, this device or the
  // paired devices change.
  private deviceSources(): string[] {
    return this.deviceFilter.sources(this.syncedItems, this.ownDeviceId, this.trustedDevices,
      (trusted: TrustedDevice[]): KnownDevice[] => trusted.map((t: TrustedDevice): KnownDevice => ({
        id: t.publicKey,
        name: t.name !== undefined && t.name.length > 0 ? t.name : null,
        trusted: true,
      })));
  }

  // The filter in effect: the chosen device while it is still a source, else All.
  private activeDeviceFilter(): string {
    return resolveDeviceFilter(this.syncedDeviceFilter, this.deviceSources());
  }

  // The Synced list narrowed to that device: the same array until the list or
  // the filter changes, so the rows built from it (syncedRows) stay cached.
  private filteredSyncedItems(): SyncedItem[] {
    return this.deviceFilter.filtered(this.syncedItems, this.syncedDeviceFilter, this.deviceSources());
  }

  // That list as the "Files & media" strip's pictures and files (twins of an
  // item before them dropped, as the cards drop theirs) and the cards' items.
  private filesSplit(): FilesSplit<SyncedItem> {
    return this.filesSplitMemo.split(this.filteredSyncedItems(),
      (media: SyncedItem[]): SyncedItem[] => foldTwins<SyncedItem>(media, syncedItemKey));
  }

  // The strip shows only when the (narrowed) list has a picture or a file.
  private filesShown(): boolean {
    return this.filesSplit().media.length > 0;
  }

  // The grid's sections for what it draws now: written in the same pass that
  // changes its FlowItems (this is read where the WaterFlow is built), so the
  // counts always match them.
  private syncedFlowSections(split: boolean): WaterFlowSections {
    const keeper: FlowSectionsKeeper = split ? this.flowSectionsSplit : this.flowSectionsSingle;
    return keeper.apply(flowSectionPlan(this.filesShown(), this.syncedRows().length, this.syncedGridColumnCount()));
  }

  // A WaterFlow only reads the changes made since it last looked, so the next
  // one built here must start from an empty set of sections.
  private resetFlowSections(split: boolean): void {
    (split ? this.flowSectionsSplit : this.flowSectionsSingle).reset();
  }

  private toggleFilesCollapsed(): void {
    tapHaptic();
    const collapsed: boolean = !this.filesCollapsed;
    if (this.reduceMotion) {
      this.filesCollapsed = collapsed;
    } else {
      this.getUIContext().animateTo({ curve: curves.springMotion(0.3, 0.85) }, () => { this.filesCollapsed = collapsed; });
    }
  }

  // A file tile's second line: "PDF · 2.4 MB", or the size alone.
  private filesTileDetail(item: SyncedItem): string {
    const size: string = formatFileSize(this.filePayloadOf(item)?.FileSize ?? 0);
    const extension: string = this.cardExtensionText(item);
    return extension.length > 0 ? `${extension} · ${size}` : size;
  }

  // Whether the device chips show under the Synced title: on a phone or a
  // medium window, when there are two devices or more to choose between.
  private chipsInBar(): boolean {
    return !this.sidebarShown() && offersChoice(this.deviceSources());
  }

  private deviceOnline(deviceId: string): boolean {
    void this.connectedCount;
    void this.linkChanges;
    return this.syncManager?.isProven(deviceId) ?? false;
  }

  // Keeps the chips' and sidebar's choices in step with what they are built
  // from (a @Watch on each of those states), and puts the filter back to All
  // once its device is no longer a source.
  refreshDeviceChoices(): void {
    const sources: string[] = this.deviceSources();
    if (resolveDeviceFilter(this.syncedDeviceFilter, sources) !== this.syncedDeviceFilter) {
      this.syncedDeviceFilter = ALL_DEVICES;
      return; // its own @Watch comes back here
    }
    this.deviceFilter.refresh(sources, this.ownDeviceId, this.syncedDeviceFilter, {
      labelOf: (id: string): string => this.sourceLabelFor(id),
      onlineOf: (id: string): boolean => this.deviceOnline(id),
    }, this.str($r('app.string.synced_filter_all')));
  }

  // A chip or a sidebar device row: Synced, narrowed to that device. The list
  // changes in one animateTo, as when new cards join it (see showSynced).
  private selectDeviceFilter(deviceId: string): void {
    if (this.currentTabIndex !== SYNCED_TAB) this.currentTabIndex = SYNCED_TAB;
    if (deviceId === this.syncedDeviceFilter) return;
    tapHaptic();
    if (this.reduceMotion) {
      this.getUIContext().animateTo({ duration: 120, curve: Curve.EaseInOut }, () => { this.syncedDeviceFilter = deviceId; });
    } else {
      this.getUIContext().animateTo({ curve: curves.springMotion(0.3, 0.85) }, () => { this.syncedDeviceFilter = deviceId; });
    }
  }

  // A sidebar tab row. Synced shows every device again; a tap on the tab that
  // is showing goes back to its main screen, as on the tab bar.
  private selectSidebarTab(index: number): void {
    if (index === SYNCED_TAB) this.selectDeviceFilter(ALL_DEVICES);
    if (index === this.lastShownTab) {
      this.returnTabToMain(index, true);
    } else {
      this.currentTabIndex = index;
    }
  }

  // ComponentContent slots do not follow a light/dark switch by themselves.
  onColorModeChanged(): void {
    this.deviceFilter.updateConfiguration();
    this.pairingSlot?.updateConfiguration();
    this.pairingBarStack?.updateConfiguration();
  }

  // ---- stacks: the items one history batch brought, as one card ----

  // The rows of the Synced list: an ordinary card, or one stack standing for
  // the items of a batch (see SyncedRows.buildRows). Worked out again when the
  // list changes, and once for all the rows that ask.
  private syncedRows(): StackRow<SyncedItem>[] {
    // Narrowed to the chosen device first (the same array for as long as the
    // list and the filter stay), so a twin from another device never hides a
    // card of this one, and the cache below holds.
    // Pictures and files are the strip's (see filesSplit): the cards are the
    // rest, the same array while the narrowed list stays.
    const items: SyncedItem[] = this.filesSplit().clips;
    if (items !== this.rowsSource) {
      this.rowsSource = items;
      // One card per content: a twin of a card above it is not drawn.
      const shown: SyncedItem[] = foldTwins<SyncedItem>(items, syncedItemKey);
      this.rowsItemCount = shown.length;
      // A batch that also brought pictures or files announced their number
      // too; those are in the strip, so such a stack forms only from the
      // text that is here (no phantom layers that vanish when it settles).
      const mixed: Set<string> = stripGroupIds<SyncedItem>(this.filteredSyncedItems());
      this.rowsCache = buildRows<SyncedItem>(shown, (groupId: string): boolean => !mixed.has(groupId));
      this.rowsByFront = new Map<string, StackRow<SyncedItem>>();
      for (const row of this.rowsCache) this.rowsByFront.set(row.front.id, row);
    }
    return this.rowsCache;
  }

  // Items hidden behind the card of this item: 0 unless it is the front of a
  // stack. Asked for where the card is built, so a card that stays in the
  // list is still told when its stack shrinks or opens.
  private stackBehind(itemId: string): number {
    this.syncedRows();
    const row: StackRow<SyncedItem> | undefined = this.rowsByFront.get(itemId);
    return row === undefined ? 0 : hiddenCount(row);
  }

  // The room a stack's front card keeps free at its bottom for the handle (0
  // for any other card), so the handle sits in the middle of its touch area
  // without covering the card's text.
  private stackHandleRoom(itemId: string): number {
    return this.stackBehind(itemId) > 0 ? StackMotion.HANDLE_ROOM_VP : 0;
  }

  private stackGroup(itemId: string): string {
    this.syncedRows();
    const row: StackRow<SyncedItem> | undefined = this.rowsByFront.get(itemId);
    return row === undefined ? '' : row.groupId;
  }

  // The fill of a layer behind a card: the cards' own, with the "Card
  // transparency" setting applied.
  private stackLayerFill(): string {
    return this.colorWithAlpha($r('app.color.card_surface'), 1 - Math.max(0, this.cardTransparency) / 100);
  }

  private stackBadgeFill(): string {
    return this.colorWithAlpha(themeFor(this.accentTheme).color, 1);
  }

  private withGroup(item: SyncedItem, groupId: string, expected: number): SyncedItem {
    return {
      id: item.id,
      type: item.type,
      preview: item.preview,
      content: item.content,
      deviceId: item.deviceId,
      time: item.time,
      fromPeer: item.fromPeer,
      groupId,
      blockId: item.blockId,
      stamp: item.stamp,
      expected,
      contentKey: item.contentKey,
      pictureName: item.pictureName,
    };
  }

  // The user opened a stack (`stretch`, 0 to 1, is how far its layers had been
  // pulled apart): its items become ordinary cards, and it never stacks again.
  // The list changes in one animateTo, so the cards below move down smoothly.
  // The items are real cards from then on, and each starts exactly where the
  // layer that stood for it was, behind the front card, and slides out to its
  // place (see revealRowShown). They are hidden until their row has been laid
  // out, because only then is it known where the place is.
  private expandStack(groupId: string, stretch: number): void {
    const row: StackRow<SyncedItem> | undefined = this.syncedRows().find((r: StackRow<SyncedItem>) => r.groupId === groupId);
    if (row === undefined) return;
    tapHaptic();
    this.clearReveal();
    // What each member was (group and expected size), in case the finger that
    // opened the stack comes back before it is lifted (see collapseStack).
    this.openedStack = new Map<string, number>();
    for (const item of this.syncedItems) {
      if (item.groupId === groupId) this.openedStack.set(item.id, item.expected);
    }
    this.openedStackGroup = groupId;
    this.batchGroups.opened(groupId);
    this.revealStretch = stretch;
    this.revealFrontId = row.front.id;
    // The room under the front card that the stack's layers took; its row is
    // that much taller than the card.
    this.revealPeekRoom = Math.min(StackMotion.MAX_LAYERS, hiddenCount(row)) * StackMotion.PEEK_VP;
    // memberIds[0] is the front card, which stays; 1 is the one behind it.
    const hidden: RevealMotion[] = [];
    for (let i = 1; i < row.memberIds.length; i++) {
      if (!revealAnimates(i)) continue; // the rest of a large stack just appears in place
      this.revealPending.set(row.memberIds[i], i);
      hidden.push(new RevealMotion(row.memberIds[i], 0, 0, 1, 0));
    }
    this.revealMotions = hidden;
    const opened: SyncedItem[] = dissolveGroup<SyncedItem>(this.syncedItems, groupId,
      (item: SyncedItem, id: string, expected: number) => this.withGroup(item, id, expected));
    if (this.reduceMotion) {
      this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseInOut }, () => { this.syncedItems = opened; });
    } else {
      this.getUIContext().animateTo({ curve: curves.springMotion(0.4, 0.85) }, () => { this.syncedItems = opened; });
    }
    // A row that is never laid out (scrolled far away) must not stay hidden.
    this.revealSafetyTimer = setTimeout(() => {
      this.revealSafetyTimer = -1;
      const stuck: string[] = [];
      this.revealPending.forEach((index: number, id: string) => { stuck.push(id); });
      this.revealPending.clear();
      if (stuck.length > 0) this.revealMotions = this.revealMotions.filter((m: RevealMotion) => stuck.indexOf(m.id) === -1);
    }, 600);
    this.revealTimer = setTimeout(() => { this.revealTimer = -1; this.clearReveal(); }, 1800);
  }

  // The row of a card that an opened stack revealed has been laid out: now its
  // place is known, so the card is put where its layer was, behind the front
  // card, and slides out from there with a spring, each 30 ms after the one
  // before. Called by every row of the list when it has been laid out.
  private revealRowShown(itemId: string): void {
    const index: number | undefined = this.revealPending.get(itemId);
    if (index === undefined) return;
    this.revealPending.delete(itemId);
    if (this.reduceMotion) {
      this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseInOut }, () => { this.showRevealed(itemId); });
      return;
    }
    const front: RectVp | null = this.rectOf(this.revealFrontId);
    const own: RectVp | null = this.rectOf(itemId);
    if (front === null || own === null) {
      this.showRevealed(itemId);
      return;
    }
    // The card starts as the layer that stood for it: as narrow as the layer,
    // its bottom edge peeking out below the front card where the layer's did.
    const scale: number = 1 - startInsetFraction(index, own.w);
    const cardBottom: number = front.y + front.h - this.revealPeekRoom;
    const dx: number = (front.x + front.w / 2) - (own.x + own.w / 2);
    const dy: number = (cardBottom + startPeekVp(index, this.revealStretch) - own.h * scale / 2) - (own.y + own.h / 2);
    // A list draws a row over the ones before it, so the card cannot be hidden
    // behind the front card; instead it is invisible at first and fades in as it
    // slides out from under it.
    const start: RevealMotion = new RevealMotion(itemId, dx, dy, scale, 1);
    this.revealStarts.set(itemId, start);
    this.setMotion(start);
    // One frame at the start, then the slide.
    setTimeout(() => {
      const delay: number = staggerDelayMs(index);
      this.getUIContext().animateTo({ curve: curves.springMotion(0.45, 0.8), delay: delay },
        () => { this.setMotion(new RevealMotion(itemId, 0, 0, 1, 1)); });
      this.getUIContext().animateTo({ duration: 160, delay: delay + 90, curve: Curve.EaseOut },
        () => { this.showRevealed(itemId); });
    }, 24);
  }

  // Where a component is, in vp (null when it cannot be found).
  private rectOf(itemId: string): RectVp | null {
    try {
      const ui: UIContext = this.getUIContext();
      const info = ui.getComponentUtils().getRectangleById(this.rowDomId(itemId));
      if (info.size.width <= 0 || info.size.height <= 0) return null;
      return new RectVp(ui.px2vp(info.windowOffset.x), ui.px2vp(info.windowOffset.y), ui.px2vp(info.size.width), ui.px2vp(info.size.height));
    } catch (e) {
      return null;
    }
  }

  // An id for a row's component, to find where it is (see rectOf).
  private rowDomId(itemId: string): string {
    return `syncedRow${this.idHash(itemId)}`;
  }

  private idHash(text: string): number {
    let h: number = 0;
    for (let i = 0; i < text.length; i++) h = (h * 31 + text.charCodeAt(i)) | 0;
    return h;
  }

  // Ids for a card, its picture and the rest of a picture card (its footer),
  // to measure and picture them for the zoom (see prepareZoom).
  private cardDomId(itemId: string): string {
    return `syncedCard${this.idHash(itemId)}`;
  }

  private cardPicDomId(itemId: string): string {
    return `syncedPic${this.idHash(itemId)}`;
  }

  private cardPartDomId(itemId: string): string {
    return `syncedPart${this.idHash(itemId)}`;
  }

  private deviceCardDomId(deviceId: string): string {
    return `deviceCard${this.idHash(deviceId)}`;
  }

  private setMotion(next: RevealMotion): void {
    const rest: RevealMotion[] = this.revealMotions.filter((m: RevealMotion) => m.id !== next.id);
    rest.push(next);
    this.revealMotions = rest;
  }

  private motionFor(itemId: string): RevealMotion | undefined {
    return this.revealMotions.find((m: RevealMotion) => m.id === itemId);
  }

  private revealTranslate(itemId: string): TranslateOptions {
    const m: RevealMotion | undefined = this.motionFor(itemId);
    return m === undefined ? { x: 0, y: 0 } : { x: m.dx, y: m.dy };
  }

  private revealScale(itemId: string): ScaleOptions {
    const m: RevealMotion | undefined = this.motionFor(itemId);
    return m === undefined ? { x: 1, y: 1 } : { x: m.scale, y: m.scale };
  }

  private revealOpacity(itemId: string): number {
    const m: RevealMotion | undefined = this.motionFor(itemId);
    if (m === undefined) return 1;
    return this.revealVisible.indexOf(itemId) !== -1 ? 1 : 0;
  }

  private showRevealed(itemId: string): void {
    if (this.revealVisible.indexOf(itemId) === -1) this.revealVisible = [...this.revealVisible, itemId];
  }

  // The reveal is over (or another starts): nothing is hidden or offset any more.
  private clearReveal(): void {
    if (this.revealTimer !== -1) clearTimeout(this.revealTimer);
    if (this.revealSafetyTimer !== -1) clearTimeout(this.revealSafetyTimer);
    this.revealTimer = -1;
    this.revealSafetyTimer = -1;
    this.revealPending.clear();
    this.revealStarts.clear();
    if (this.revealMotions.length > 0) this.revealMotions = [];
    if (this.revealVisible.length > 0) this.revealVisible = [];
    this.revealFrontId = '';
  }

  // The finger that opened a stack came back up before it was lifted: the
  // items go back into their stack, each sliding back behind the front card to
  // where its layer was (see rowTransition). Only possible for the stack that
  // was just opened.
  private collapseStack(groupId: string): void {
    if (this.openedStackGroup !== groupId || this.openedStack.size === 0) return;
    tapHaptic();
    const members: Map<string, number> = this.openedStack;
    this.openedStack = new Map<string, number>();
    this.openedStackGroup = '';
    this.batchGroups.reclosed(groupId);
    // Cards still waiting to be laid out never moved: they just go.
    this.revealPending.clear();
    if (this.revealSafetyTimer !== -1) { clearTimeout(this.revealSafetyTimer); this.revealSafetyTimer = -1; }
    // Let the remaining cards leave with the slide of rowTransition; the front
    // card stays above them until they have gone.
    this.revealMotions = this.revealMotions.filter((m: RevealMotion) => this.revealStarts.has(m.id));
    const closed: SyncedItem[] = this.syncedItems.map((item: SyncedItem) =>
      members.has(item.id) ? this.withGroup(item, groupId, members.get(item.id) as number) : item);
    if (this.reduceMotion) {
      this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseInOut }, () => { this.syncedItems = closed; });
    } else {
      this.getUIContext().animateTo({ curve: curves.springMotion(0.4, 0.85) }, () => { this.syncedItems = closed; });
    }
    if (this.revealTimer !== -1) clearTimeout(this.revealTimer);
    this.revealTimer = setTimeout(() => { this.revealTimer = -1; this.clearReveal(); }, 700);
  }

  // How a row comes in when it is added to the list, and leaves it: a stack
  // that has just arrived, or a new card, scales up from small; a card of a
  // stack that has just been opened leaves (the finger came back) by sliding
  // back behind the front card to where its layer was; anything else comes in
  // as it always did. With "reduce animations" on, short fades and nothing else.
  // A revealed card's way in is not here but in revealRowShown, because where
  // it starts is only known once it has been laid out.
  private rowTransition(itemId: string): TransitionEffect {
    // Read, so this is worked out again when a card's slide has been set up.
    void this.revealMotions;
    const start: RevealMotion | undefined = this.revealStarts.get(itemId);
    if (start !== undefined) {
      if (this.reduceMotion) {
        return TransitionEffect.asymmetric(TransitionEffect.IDENTITY,
          TransitionEffect.OPACITY.animation({ duration: 150, curve: Curve.EaseInOut }));
      }
      return TransitionEffect.asymmetric(TransitionEffect.IDENTITY,
        TransitionEffect.translate({ x: start.dx, y: start.dy })
          .combine(TransitionEffect.scale({ x: start.scale, y: start.scale }))
          .animation({ curve: curves.springMotion(0.4, 0.9) }));
    }
    if (this.freshStacks.has(itemId) || this.freshItems.has(itemId)) {
      if (this.reduceMotion) return TransitionEffect.OPACITY.animation({ duration: 150, curve: Curve.EaseInOut });
      return TransitionEffect.OPACITY
        .combine(TransitionEffect.scale({ x: 0.6, y: 0.6 }))
        .animation({ curve: curves.springMotion(0.3, 0.85) });
    }
    return TransitionEffect.IDENTITY;
  }

  // A card of the list or the grid in its stack wrapper (see StackedCard):
  // the wrapper adds nothing to an ordinary card. It hands the card what the
  // "+N" count at the end of its footer is to show (see StackBadge).
  @Builder
  syncedListRow(item: SyncedItem) {
    StackedCard({
      front: (chrome: StackChrome): void => { this.syncedItemCard(item, chrome) },
      behind: this.stackBehind(item.id),
      groupId: this.stackGroup(item.id),
      layerFill: this.stackLayerFill(),
      reduceMotion: this.reduceMotion,
      onExpand: (groupId: string, stretch: number): void => { this.expandStack(groupId, stretch); },
      onCollapse: (groupId: string): void => { this.collapseStack(groupId); },
    })
  }

  @Builder
  syncedGridRow(item: SyncedItem) {
    StackedCard({
      front: (chrome: StackChrome): void => { this.syncedGridTextCard(item, chrome) },
      behind: this.stackBehind(item.id),
      groupId: this.stackGroup(item.id),
      layerFill: this.stackLayerFill(),
      reduceMotion: this.reduceMotion,
      onExpand: (groupId: string, stretch: number): void => { this.expandStack(groupId, stretch); },
      onCollapse: (groupId: string): void => { this.collapseStack(groupId); },
    })
  }

  // The list used to be filled only by live callbacks, so it came up empty
  // after every restart even though up to MAX_HISTORY_ITEMS (100) entries were saved (Android
  // rebuilds its list from history the same way). Needs ownDeviceId, to tell
  // this device's own entries from peers'.
  private async loadHistoryIntoList(): Promise<void> {
    const saved: ClipboardEntry[] = (await this.syncManager?.getHistory()) ?? [];
    // The pictures' keys off the UI thread, before the cards ask for them.
    await primeContentKeys(saved);
    // Timestamps are .NET round-trip ISO strings, which sort as text once
    // canonicalised (a relay may have trimmed their fraction).
    const restored: SyncedItem[] = saved
      .slice()
      .sort((a: ClipboardEntry, b: ClipboardEntry) => {
        const at = canonicalTimestamp(a.Timestamp);
        const bt = canonicalTimestamp(b.Timestamp);
        return at < bt ? 1 : (at > bt ? -1 : 0);
      })
      .map((entry: ClipboardEntry) => this.syncedItemFor(entry, entry.DeviceId !== this.ownDeviceId));
    // Anything that arrived live while this was loading stays on top.
    const liveIds: Set<string> = new Set(this.syncedItems.map((i: SyncedItem) => i.id));
    this.syncedItems = [...this.syncedItems, ...restored.filter((i: SyncedItem) => !liveIds.has(i.id))].slice(0, MAX_HISTORY_ITEMS);
  }

  // Human-readable label for whichever device an item came from: this
  // device, else the peer's name (its trust record's, else its beacon's -
  // see peerLabel), else its short id ("Device XXXX·XXXX", the same label
  // every platform shows). It used to be the peer's IP address, which says
  // nothing about which of your devices it was. Called while the byline is
  // drawn, so the states it reads (trustedDevices, receivedBeacons) keep it
  // current when a name arrives or changes.
  private sourceLabelFor(deviceId: string): string {
    if (deviceId === this.ownDeviceId) return this.str($r('app.string.synced_this_device'));
    return this.peerLabel(deviceId);
  }

  // "20:53 · This device" - the byline under an item. A Resource built while
  // the item is drawn, so it is worded in the current language (the time is
  // HH:MM whatever it is).
  private bylineText(item: SyncedItem): Resource {
    return $r('app.string.synced_byline', item.time, this.sourceLabelFor(item.deviceId));
  }

  // The time, and the device an item came from when that is another one -
  // what a Synced card's footer starts with, as on Android and iOS. One Text,
  // so when a narrow grid card runs out of room the device's name is what the
  // ellipsis cuts, never the time ahead of it.
  private cardBylineText(item: SyncedItem): ResourceStr {
    return item.deviceId === this.ownDeviceId ? item.time : this.bylineText(item);
  }

  // What a Synced card's footer shows at its far end: a file's extension
  // ("PDF"), also for a file shown as a picture. '' for anything else. The
  // preview of a file is its safe name (see previewFor).
  private cardExtensionText(item: SyncedItem): string {
    return item.type === 'file' ? fileExtensionLabel(item.preview) : '';
  }

  // The preview text, or - for an image, or a file with no usable name,
  // whose preview is empty (see previewFor) - the word for it. A Resource, so
  // it follows a language change.
  private previewLabel(item: SyncedItem): ResourceStr {
    if (item.preview.length > 0) return item.preview;
    if (item.type === 'image') return $r('app.string.item_image');
    if (item.type === 'file') return $r('app.string.item_file');
    return item.preview;
  }

  // The app's one accent colour, from the chosen theme. HarmonyOS gives apps
  // no wallpaper palette (Android's "use wallpaper colours") and no
  // user-facing system accent, so the Me screen offers a theme picker
  // instead. Read during build, so every call site re-renders on a change.
  private accent(): ResourceColor {
    return themeFor(this.accentTheme).color;
  }

  private selectedThemeKey(): string {
    return themeFor(this.accentTheme).key;
  }

  private selectedThemeName(): Resource {
    return themeFor(this.accentTheme).name;
  }

  private materialCard(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.THIN });
  }

  // Per "组件适配沉浸光感" (component adaptation guide): buttons take
  // systemMaterial directly as a component-level immersive-material
  // attribute. interactive (press deforms) and lightEffect (light follows
  // the finger) are the tactile feedback replacing the plain default press
  // state - lightEffect.color is the one app accent color, reused here and
  // everywhere else it applies, rather than defaulting to white.
  //
  // Per the systemMaterial reference, a Button's material only renders in
  // a Navigation/NavDestination title bar or a bottom TabBar - in page
  // content (every current caller) it's inactive and the Button's
  // backgroundColor is what shows. So those buttons set
  // backgroundColor(accentTint()) BEFORE .systemMaterial() (set after, it
  // would stack on top of an active material); materialColor carries the
  // same tint for wherever the material does render.
  private buttonMaterial(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.THIN,
      materialColor: this.accentTint(),
      interactive: true,
      colorInvert: true,
      lightEffect: { color: this.accent() },
    });
  }

  // The accent as a translucent fill for tinted secondary buttons - the
  // theme's stand-in for sys.color.comp_emphasize_secondary ("20% brand
  // background", i.e. the system blue at alpha 0x33), which is what these
  // buttons used before and why they stayed blue under every theme.
  // Translucent also because a material's materialColor must not be
  // opaque (it would hide the material entirely).
  private accentTint(): ResourceColor {
    return this.colorWithAlpha(themeFor(this.accentTheme).color, ACCENT_TINT_ALPHA);
  }

  // The long-press menu's own material - THICK is the documented default
  // for menus (vs. THIN for buttons/cards), for a more opaque backdrop
  // behind menu text.
  private menuMaterial(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.THIN,
      interactive: true,
      lightEffect: { color: this.accent() },
    });
  }

  // ---------------------------------------------------------------------
  // Design tokens.
  //
  // Every color here is either a sys.color.* token (which the system
  // re-resolves per light/dark theme automatically) or a saturated chip
  // fill that carries its own white glyph. That split is deliberate: the
  // old scheme tinted the whole CARD per type (#EAF2FF/#F3E8FF/#FFF4E5)
  // and colored the preview TEXT to match, so in dark mode the text
  // followed the theme to near-white while the card stayed a fixed pale
  // tint - white on cream, i.e. invisible. Surfaces and text now come
  // exclusively from tokens; type identity moved onto a small solid icon
  // chip, which stays legible against any background in either theme
  // because it supplies both its own fill and its own contrast.
  // ---------------------------------------------------------------------

  // Surface for every card. An opaque app colour rather than
  // sys.color.comp_background_list_card: that token is translucent in dark
  // mode (about 10% white - measured on-device as RGB 25 over black, but
  // warm-tinted once the bottom glow was behind it), so the glow showed
  // through the cards. card_surface is the same colour it resolves to over
  // the black page (#191919), and white in light mode.
  private cardSurface(): ResourceColor {
    return $r('app.color.card_surface');
  }

  // A card's backgroundColor: card_surface with the "Card transparency"
  // setting applied as the colour's own alpha, so only the surface fades -
  // an .opacity() on the card would fade its text and icons too.
  //
  // Deliberately not a .background(builder) layer: those never re-render
  // (on-device, the fill ignored the slider whether the value was read in
  // the builder, passed in as an argument, or held by a child component
  // with its own @StorageProp - a background layer isn't part of the page's
  // UI tree, so its updates are never flushed). A plain attribute is.
  private cardFill(): ResourceColor {
    if (this.cardTransparency <= 0) {
      return this.cardSurface();
    }
    return this.colorWithAlpha($r('app.color.card_surface'), 1 - this.cardTransparency / 100);
  }

  // A card's fill with its long-press menu in mind. The menu lifts a snapshot
  // of the card over the original, and a snapshot of a see-through card lets
  // the original show through it (the text twice, a few pixels apart). So a
  // card is solid from the moment it is pressed until its menu closes, and
  // back to the slider's transparency after. `key` is the card's own: an
  // item's id, or deviceCardKey for a device.
  cardFillFor(key: string): ResourceColor {
    return this.pressedCardKey === key || this.menuCardKey === key ? this.cardSurface() : this.cardFill();
  }

  deviceCardKey(deviceId: string): string {
    return `device:${deviceId}`;
  }

  // A card's or device row's long press opens its menu. The finger lifted
  // right after it is still a tap to onClick, which would open the item
  // behind the menu: the press is noted here, and endsLongPress takes that
  // one click (a new touch clears it, see cardTouch).
  openMenuByLongPress(key: string): void {
    this.longPressKey = key;
    this.menuShownKey = key;
    // From here the menu has the finger: the card springs back to its size now
    // (staying solid, see cardFillFor), not when the menu closes.
    this.menuCardKey = key;
    this.setPressedCard('');
  }

  // The press: a little smaller while a finger is on the card, as clickEffect
  // was, and back to size when it lifts or the card's menu opens.
  pressScaleFor(key: string): ScaleOptions {
    const scale: number = this.pressedCardKey === key ? CARD_PRESS_SCALE : 1;
    return { x: scale, y: scale };
  }

  private setPressedCard(key: string): void {
    if (this.pressedCardKey === key) return;
    this.getUIContext().animateTo({ curve: curves.springMotion(0.25, 0.9) }, () => { this.pressedCardKey = key; });
  }

  endsLongPress(key: string): boolean {
    if (this.longPressKey !== key) return false;
    this.longPressKey = '';
    return true;
  }

  // Wired to a card's onTouch. Solid on the finger going down; plain again
  // when it lifts, the touch is taken over (a scroll or a drag cancels it) or
  // the finger moves more than a few vp - a scroll that starts on a card
  // should not leave it solid.
  cardTouch(key: string, event: TouchEvent): void {
    const point: TouchObject = event.changedTouches[0];
    if (event.type === TouchType.Down) {
      this.longPressKey = '';
      this.touchStartX = point.x;
      this.touchStartY = point.y;
      this.setPressedCard(key);
    } else if (event.type === TouchType.Move) {
      if (this.pressedCardKey === key &&
        (Math.abs(point.x - this.touchStartX) > CARD_PRESS_MOVE_SLOP_VP || Math.abs(point.y - this.touchStartY) > CARD_PRESS_MOVE_SLOP_VP)) {
        this.setPressedCard('');
      }
    } else if (this.pressedCardKey === key) {
      this.setPressedCard('');
    }
  }

  // A colour resource's ARGB for the current light/dark mode. Cached per
  // mode; reading colorMode here is also what re-runs the caller's
  // attribute when the mode flips.
  private resolveColor(res: Resource): number {
    const key: string = `${this.colorMode}:${res.id}`;
    let argb: number | undefined = this.resolvedColors.get(key);
    if (argb === undefined) {
      try {
        argb = getContext(this).resourceManager.getColorSync(res.id);
      } catch (e) {
        // This runs mid-render, where a throw would take the page down -
        // a mid grey is a visible but harmless stand-in. Not cached, so
        // the next render tries again.
        return 0xFF808080;
      }
      this.resolvedColors.set(key, argb);
    }
    return argb;
  }

  // '#AARRGGBB' for a colour resource with its alpha scaled by `alpha`
  // (0-1). A string rather than a number: ArkUI reads a number whose top
  // byte is 0 as opaque RGB, so a fully transparent colour would come out
  // solid.
  private colorWithAlpha(res: Resource, alpha: number): string {
    const argb: number = this.resolveColor(res);
    const a: number = Math.round(((argb >>> 24) & 0xFF) * Math.min(1, Math.max(0, alpha)));
    const rgb: number = argb & 0xFFFFFF;
    return `#${a.toString(16).padStart(2, '0')}${rgb.toString(16).padStart(6, '0')}`;
  }

  // Icon for a content type. 'link' and 'key' are display-only refinements
  // of a 'text' entry (see chipKindFor) - the sync protocol itself only
  // knows text/image/file.
  private typeIcon(kind: string): Resource {
    if (kind === 'image') return $r('app.media.ic_chip_image');
    if (kind === 'file') return $r('app.media.ic_chip_file');
    if (kind === 'link') return $r('app.media.ic_chip_link');
    if (kind === 'key') return $r('app.media.ic_chip_key');
    return $r('app.media.ic_chip_text');
  }

  // Narrows a stored item down to the chip it should show. A URL and a raw
  // key blob are both stored as 'text' but are worth telling apart at a
  // glance - they were previously indistinguishable.
  // List rows get the short preview; grid cells are tall enough to show
  // the real body, which is what the 80-char preview was hiding behind an
  // ellipsis. Capped so one long note cannot blow past itemConstraintSize.
  private cardBodyText(item: SyncedItem): ResourceStr {
    if (this.syncedViewMode === 'list' || item.type !== 'text') return this.previewLabel(item);
    const full: string = item.content;
    return full.length > 280 ? `${full.slice(0, 280)}…` : full;
  }

  private chipKindFor(item: SyncedItem): string {
    // A file that is really a picture is an image to look at, like a native one.
    if (item.type === 'image' || this.imagePreviewUri(item) !== null) return 'image';
    if (item.type === 'file') return 'file';
    if (this.looksLikeOpaqueData(item.preview)) return 'key';
    const t: string = item.preview.trim();
    if (t.startsWith('http://') || t.startsWith('https://')) return 'link';
    return 'text';
  }

  // True when a preview is machine noise rather than something a human
  // copied on purpose - a key, hash, token or base64 blob. Long, unbroken,
  // and drawn only from a hex/base64-ish alphabet. These dominated the
  // list visually while carrying almost no scannable information, so the
  // card renders them as a labeled, monospaced, single-line fragment
  // instead of two lines of raw characters.
  private looksLikeOpaqueData(text: string): boolean {
    if (text.length < 40) return false;
    if (text.includes(' ')) return false;
    return /^[A-Za-z0-9+/=_-]+\.{0,3}$/.test(text);
  }

  // Real official long-press menu (bindContextMenu, confirmed to support
  // systemMaterial via ContextMenuOptions) instead of a hand-rolled
  // gesture+conditional-row hack - gets the native menu animation/backdrop
  // for free. "Copy" only for text; every type gets Share (the real system
  // share sheet, which already has Save to gallery / Save to Files, so none of
  // that is an item of ours); a file also gets Open and Save (a document
  // picker, which needs no security component).
  @Builder
  itemActionMenu(item: SyncedItem) {
    Menu() {
      if (item.type === 'text') {
        // Colour is baked into these assets, like every other icon here -
        // see settingsRow for why (.fillColor cannot reach stroke-drawn
        // art). MenuItem is the strictest case of it: MenuItemOptions has
        // no colour field at all, so even a fill-based icon could not be
        // tinted from code. The light/dark resource pair is what makes it
        // adapt.
        MenuItem({ content: $r('app.string.action_copy'), startIcon: $r('app.media.ic_menu_copy') }).onClick(() => { tapHaptic(); this.copyItemContent(item); })
      }
      // The system share symbol, as on the detail page's title bar, so both
      // places show the same Share.
      MenuItem({
        content: $r('app.string.action_share'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.share')).fontColor([$r('sys.color.icon_primary')])
      }).onClick(() => { tapHaptic(); void this.shareItem(item); })
      if (item.type !== 'text') {
        // Files and pictures alike (a picture saves as a file, through the
        // same picker, not to the gallery). Same shape as the preview title bar's Open button
        // (sys.symbol.arrow_right_up_and_square), drawn in this menu's
        // stroke style.
        MenuItem({ content: $r('app.string.action_open'), startIcon: $r('app.media.ic_menu_open') }).onClick(() => { tapHaptic(); void this.openFileWithSystem(item); })
        MenuItem({ content: $r('app.string.action_save_file'), startIcon: $r('app.media.ic_menu_save_file') }).onClick(() => { tapHaptic(); void this.saveFileToDocuments(item); })
      }
      // Every type, last. Removes the item from this device only.
      MenuItem({ content: $r('app.string.action_delete'), startIcon: $r('app.media.ic_menu_delete') }).onClick(() => { tapHaptic(); this.confirmDeleteItem(item); })
    }
  }

  // Small square chip carrying a type's identity - a real thumbnail when
  // the item has an image, otherwise a solid colored tile with a glyph.
  // Shared by the list card and (at a larger size) nothing else, so the
  // size is a parameter rather than a second near-duplicate builder.
  // Thumbnails decode at the size they're shown (autoResize, off by
  // default): a received image file can be a 50 MP photo, and a list of
  // them decoded whole would hold hundreds of MB.
  @Builder
  typeChip(item: SyncedItem, size: number) {
    if (item.type === 'image') {
      Image(`data:image/png;base64,${item.content}`)
        .width(size)
        .height(size)
        .borderRadius(size / 3.2)
        .objectFit(ImageFit.Cover)
        .autoResize(true)
    } else if (this.imagePreviewUri(item) !== null) {
      Image(this.imagePreviewUri(item) as string)
        .width(size)
        .height(size)
        .borderRadius(size / 3.2)
        .objectFit(ImageFit.Cover)
        .autoResize(true)
    } else {
      this.typeGlyphTile(item, size)
    }
  }

  // The solid colored tile with a type's glyph, never a thumbnail - a
  // picture gets the image glyph (see chipKindFor). Alone, it is what the
  // grid cards' footer uses (see syncedCardFooter); a file tile draws the
  // same tile with its kind of file's own glyph (see StripFileFace).
  @Builder
  typeGlyphTile(item: SyncedItem, size: number) {
    Stack() {
      // White is baked into the chip SVGs rather than applied with
      // .fillColor(), which does not reach stroke-drawn art (see the
      // settingsRow note). The chip fill is always a saturated theme
      // colour, so one fixed white asset is correct.
      Image(this.typeIcon(this.chipKindFor(item)))
        .width(size * 0.52)
        .height(size * 0.52)
    }
    .width(size)
    .height(size)
    // The chosen theme colour for every type (the glyph carries the
    // type), so the cards follow the theme picker like everything else.
    .backgroundColor(this.accent())
    .borderRadius(size / 3.2)
  }

  // The footer every grid card ends in, whatever it holds - text, link, key,
  // picture or file: the type's glyph, the time and the device it came from
  // (see cardBylineText) on the left, a file's extension on the right, and
  // a stack's "+N" count after it. Only the glyph and the extension differ
  // between kinds. The tile fixes the row's height, so a card is the same
  // size from its first layout whatever kind it is (see syncedGridTextCard).
  @Builder
  syncedCardFooter(item: SyncedItem, chrome: StackChrome) {
    Row({ space: 6 }) {
      // The chip tile, shrunk - not a bare Image. The chip SVGs have white
      // baked in (they normally sit on a saturated tile), and fillColor
      // cannot retint stroke-drawn art, so drawing one directly onto a
      // white card left it invisible. Keeping the tile keeps the type
      // colour legible and matches the list card's language.
      this.typeGlyphTile(item, 18)
      this.cardBylineParts(item, 10, chrome)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  // "20:53 · Laptop", then "PDF", then a stack's "+N" at the far right -
  // what a card's footer row holds after its type icon (the grid card's
  // tile; the list card's chip is beside the whole card instead), laid into
  // the caller's Row. The extension and the count have no layoutWeight, so
  // they are measured first and keep their width: the byline gets what is
  // left, and pushes them to the end. The count takes no room on a card that
  // is not a stack's front (see StackBadge).
  @Builder
  cardBylineParts(item: SyncedItem, fontSize: number, chrome: StackChrome) {
    Text(this.cardBylineText(item))
      .fontSize(fontSize)
      .fontColor($r('sys.color.font_secondary'))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .layoutWeight(1)
    if (this.cardExtensionText(item).length > 0) {
      Text(this.cardExtensionText(item))
        .fontSize(fontSize)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
    }
    StackBadge({ chrome: chrome, fill: this.stackBadgeFill() })
  }

  @Builder
  syncedItemCard(item: SyncedItem, chrome: StackChrome) {
    // Every card is a text item's: pictures and files are the strip's tiles
    // (see filesTile).
    Row({ space: 12 }) {
      this.typeChip(item, 44)

      Column({ space: 3 }) {
        if (this.looksLikeOpaqueData(item.preview)) {
          // Machine noise: label what it is, then show a short fragment
          // rather than two lines of characters nobody can read. The full
          // value is still one tap away in the detail view.
          Text($r('app.string.item_encoded_data'))
            .fontSize(14)
            .fontColor($r('sys.color.font_primary'))
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.preview.slice(0, 24))
            .fontSize(11)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .wordBreak(WordBreak.BREAK_ALL)
        } else {
          Text(this.cardBodyText(item))
            .fontSize(14)
            // font_primary, not the type accent - a themed token that
            // inverts with the background instead of a fixed accent that
            // could land the same color as whatever is behind it.
            .fontColor($r('sys.color.font_primary'))
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            // BREAK_WORD (the default) for prose - BREAK_ALL here was
            // splitting ordinary words mid-character ("bro/wn fox",
            // "develo/per.huawei"). The unbreakable-blob case that
            // originally motivated BREAK_ALL no longer reaches this
            // branch: looksLikeOpaqueData catches it above and renders a
            // short labeled fragment instead.
            .wordBreak(WordBreak.BREAK_WORD)
        }
        // The footer without its own icon: the chip beside the card is it.
        // One line, always - a byline that wraps competes with the content
        // preview above it for the eye.
        Row({ space: 6 }) {
          this.cardBylineParts(item, 11, chrome)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 + this.stackHandleRoom(item.id) })
    .borderRadius(18)
    .backgroundColor(this.cardFillFor(item.id))
    .alignItems(VerticalAlign.Center)
    // Per the official Shape Clipping reference: a child that still ends
    // up measuring wider than its parent (e.g. any other future
    // unbreakable content) is NOT clipped to the parent's bounds by
    // default - it paints straight through. Explicit clip(true) is the
    // defense-in-depth backstop so a card can never bleed into its
    // WaterFlow neighbor regardless of content, matching Huawei's own
    // example of pairing clip(true) with borderRadius.
    .clip(true)
    .border(this.cardSelectBorder(item.id))
    // Measured and pictured for the zoom into the full-screen view (see
    // prepareZoom).
    .id(this.cardDomId(item.id))
    // Pressed, the card shrinks a little, as clickEffect would. Drawn here, not by
    // clickEffect: a card whose menu opens under the finger never hears it lift,
    // and clickEffect's press stayed on until the menu closed (see pressScaleFor).
    .scale(this.pressScaleFor(item.id))
    .onTouch((event: TouchEvent) => { this.cardTouch(item.id, event); })
    .onClick(() => { if (this.endsLongPress(item.id)) return; tapHaptic(); this.activateItem(item); })
    // systemMaterial belongs in bindContextMenu's OWN options (third
    // argument), not as an attribute on the Menu() inside the builder -
    // that's the actual mechanism ContextMenuOptions exposes, confirmed
    // against common.d.ts; setting it on Menu() itself (the earlier
    // attempt) silently did nothing, which is why the menu had no material.
    // hapticFeedbackMode gives a tactile tick the instant the menu opens -
    // the framework's own built-in option (confirmed in common.d.ts), not
    // a manual vibrator call. Needs ohos.permission.VIBRATE declared in
    // module.json5 (a normal/system_grant permission, unlike
    // READ_PASTEBOARD - safe to just declare, no ACL/AppGallery process).
    // Held for MENU_LONG_PRESS_MS: the menu. Moved after that: the card is
    // dragged out into another app (see menuDrag) - started here, not by
    // draggable(): the system's drag needs the finger still for 500 ms.
    .parallelGesture(GestureGroup(GestureMode.Sequence,
      LongPressGesture({ duration: MENU_LONG_PRESS_MS }).onAction(() => { this.openMenuByLongPress(item.id); }),
      PanGesture({ distance: MENU_DRAG_DISTANCE_VP })
        .onActionStart((event: GestureEvent) => { this.menuDrag(item, event); })
        .onActionEnd(() => { this.menuDragPending = null; })
        .onActionCancel(() => { this.menuDragPending = null; })))
    .bindContextMenu(this.menuShownKey === item.id, this.itemActionMenu(item), {
      systemMaterial: this.menuMaterial(),
      hapticFeedbackMode: HapticFeedbackMode.ENABLED,
      aboutToAppear: () => { this.menuCardKey = item.id; },
      onDidAppear: () => { this.menuOpened(item); },
      onDisappear: () => { this.menuShownKey = ''; this.menuClosed(); },
      // See the note at syncedGridTextCard for why preview is set.
      preview: MenuPreviewMode.IMAGE,
      // Lifted from, and put back at, the card's own size. The default starts
      // at 0.95: right after the system's own long press, which presses the card
      // down first, but this one opens on a card at full size - closing, the
      // preview shrank past the card before it went.
      previewAnimationOptions: { scale: [1.0, 1.1] },
      previewBorderRadius: 18,
      targetSpace: LengthMetrics.vp(12),
    })
  }

  // The grid's card. Every card is a text item's: pictures and files are the
  // "Files & media" strip's tiles (see filesTile). Deliberately not
  // syncedItemCard: that one leads with a 44pt chip, which in a half-width
  // cell ate roughly a third of the line length and forced everything to wrap
  // early. Here the body gets the full width and the type marker shrinks to a
  // small glyph in the bottom-left, beside the timestamp.
  //
  // Why every card's menu sets preview: without it, this overload of
  // bindContextMenu documents the menu as appearing "at the click position" -
  // anchored to the finger, which is on top of the card, so it covered it.
  // MenuPreviewMode.IMAGE lifts a snapshot of the card and lays the preview
  // and the menu out as ONE region, so the menu is placed relative to the card
  // instead of the touch point. previewBorderRadius matches the card's own
  // corners so the lifted snapshot does not show different ones from the card
  // beneath it.
  @Builder
  syncedGridTextCard(item: SyncedItem, chrome: StackChrome) {
    Column({ space: 8 }) {
      if (this.looksLikeOpaqueData(item.preview)) {
        Text($r('app.string.item_encoded_data'))
          .fontSize(14)
          .fontColor($r('sys.color.font_primary'))
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(item.preview.slice(0, 24))
          .fontSize(11)
          .fontColor($r('sys.color.font_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .wordBreak(WordBreak.BREAK_ALL)
          .width('100%')
      } else {
        Text(this.cardBodyText(item))
          .fontSize(14)
          .fontColor($r('sys.color.font_primary'))
          .fontWeight(FontWeight.Medium)
          .maxLines(8)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .wordBreak(WordBreak.BREAK_WORD)
          .width('100%')
      }

      this.syncedCardFooter(item, chrome)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 + this.stackHandleRoom(item.id) })
    .borderRadius(18)
    .backgroundColor(this.cardFillFor(item.id))
    .alignItems(HorizontalAlign.Start)
    .clip(true)
    .border(this.cardSelectBorder(item.id))
    .id(this.cardDomId(item.id))
    .scale(this.pressScaleFor(item.id))
    .onTouch((event: TouchEvent) => { this.cardTouch(item.id, event); })
    .onClick(() => { if (this.endsLongPress(item.id)) return; tapHaptic(); this.activateItem(item); })
    // Held for MENU_LONG_PRESS_MS: the menu. Moved after that: the card is
    // dragged out into another app (see menuDrag) - started here, not by
    // draggable(): the system's drag needs the finger still for 500 ms.
    .parallelGesture(GestureGroup(GestureMode.Sequence,
      LongPressGesture({ duration: MENU_LONG_PRESS_MS }).onAction(() => { this.openMenuByLongPress(item.id); }),
      PanGesture({ distance: MENU_DRAG_DISTANCE_VP })
        .onActionStart((event: GestureEvent) => { this.menuDrag(item, event); })
        .onActionEnd(() => { this.menuDragPending = null; })
        .onActionCancel(() => { this.menuDragPending = null; })))
    .bindContextMenu(this.menuShownKey === item.id, this.itemActionMenu(item), {
      systemMaterial: this.menuMaterial(),
      hapticFeedbackMode: HapticFeedbackMode.ENABLED,
      aboutToAppear: () => { this.menuCardKey = item.id; },
      onDidAppear: () => { this.menuOpened(item); },
      onDisappear: () => { this.menuShownKey = ''; this.menuClosed(); },
      preview: MenuPreviewMode.IMAGE,
      // Lifted from, and put back at, the card's own size. The default starts
      // at 0.95: right after the system's own long press, which presses the card
      // down first, but this one opens on a card at full size - closing, the
      // preview shrank past the card before it went.
      previewAnimationOptions: { scale: [1.0, 1.1] },
      previewBorderRadius: 18,
      targetSpace: LengthMetrics.vp(12),
    })
  }

  // The glyph for a kind of file (see FileGlyph).
  private fileGlyph(item: SyncedItem): Resource {
    return fileGlyphFor(item.preview);
  }

  // The "Files & media" section at the top of the Synced list or grid: its
  // header, the pictures and files as tiles in one sideways row (unless the
  // header folded them away), and the "Clips" heading over the cards when
  // there are any. Its height is fixed for a layout (see
  // filesSectionHeightVp), so the cards under it never move as tiles come.
  @Builder
  filesSection() {
    FilesSection({
      count: this.filesSplit().media.length,
      collapsed: this.filesCollapsed,
      wide: this.sidebarShown(),
      clipsCount: this.clipsShownCount(),
      showClips: this.syncedRows().length > 0,
      gutter: SYNCED_LIST_GUTTER_VP,
      onToggle: (): void => { this.toggleFilesCollapsed(); },
    }) {
      // Keyed as the cards are (see syncedItemKey), so a tile becomes a
      // picture when its bytes land, and its transfer bar comes and goes.
      ForEach(this.filesSplit().media, (item: SyncedItem) => {
        // The tile's drag picture is taken of this (see startMenuDrag).
        Stack() {
          this.filesTile(item)
        }
        .id(this.rowDomId(item.id))
        .transition(this.rowTransition(item.id))
      }, (item: SyncedItem) => this.syncedItemKey(item))
    }
  }

  // How many items the cards stand for.
  private clipsShownCount(): number {
    this.syncedRows();
    return this.rowsItemCount;
  }

  // One tile of the strip: a picture, cropped square, or a file in the grid
  // file card's language (see StripFileFace). Everything else is a card's:
  // a tap opens it (or selects it beside the split's preview, with the same
  // constant 2 vp outline), a long press opens the card's menu, and moving
  // after that drags the item out into another app.
  @Builder
  filesTile(item: SyncedItem) {
    Stack() {
      if (this.isArriving(item)) {
        StripFileFace({
          glyph: this.fileGlyph(item),
          glyphFill: this.accent(),
          name: this.previewLabel(item),
          detail: this.filesTileDetail(item),
          wide: this.sidebarShown(),
        }) {
          this.transferBar(item, false, this.sidebarShown() ? 11 : 9)
        }
      } else if (this.isPictureItem(item)) {
        Stack({ alignContent: Alignment.BottomStart }) {
          Image(this.pictureSrc(item))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .autoResize(true) // see typeChip
            .id(this.cardPicDomId(item.id))
          // The wide tiles name the device the picture came from.
          if (this.sidebarShown()) {
            StripSourceLabel({ label: this.sourceLabelFor(item.deviceId) })
          }
        }
        .width('100%')
        .height('100%')
      } else {
        StripFileFace({
          glyph: this.fileGlyph(item),
          glyphFill: this.accent(),
          name: this.previewLabel(item),
          detail: this.filesTileDetail(item),
          wide: this.sidebarShown(),
        })
      }
    }
    .width(stripTileVp(this.sidebarShown()))
    .height(stripTileVp(this.sidebarShown()))
    .borderRadius(stripTileRadiusVp(this.sidebarShown()))
    .backgroundColor(this.cardFillFor(item.id))
    .clip(true)
    .border(this.cardSelectBorder(item.id))
    .id(this.cardDomId(item.id))
    .scale(this.pressScaleFor(item.id))
    .onTouch((event: TouchEvent) => { this.cardTouch(item.id, event); })
    .onClick(() => { if (this.endsLongPress(item.id)) return; tapHaptic(); this.activateItem(item); })
    // As on the cards: held for MENU_LONG_PRESS_MS, the menu; moved after
    // that, the drag (see menuDrag).
    .parallelGesture(GestureGroup(GestureMode.Sequence,
      LongPressGesture({ duration: MENU_LONG_PRESS_MS }).onAction(() => { this.openMenuByLongPress(item.id); }),
      PanGesture({ distance: MENU_DRAG_DISTANCE_VP })
        .onActionStart((event: GestureEvent) => { this.menuDrag(item, event); })
        .onActionEnd(() => { this.menuDragPending = null; })
        .onActionCancel(() => { this.menuDragPending = null; })))
    .bindContextMenu(this.menuShownKey === item.id, this.itemActionMenu(item), {
      systemMaterial: this.menuMaterial(),
      hapticFeedbackMode: HapticFeedbackMode.ENABLED,
      aboutToAppear: () => { this.menuCardKey = item.id; },
      onDidAppear: () => { this.menuOpened(item); },
      onDisappear: () => { this.menuShownKey = ''; this.menuClosed(); },
      // See the note at syncedGridTextCard.
      preview: MenuPreviewMode.IMAGE,
      previewAnimationOptions: { scale: [1.0, 1.1] },
      previewBorderRadius: stripTileRadiusVp(this.sidebarShown()),
      targetSpace: LengthMetrics.vp(12),
    })
  }

  // Full-screen detail view for a tapped card - see openItemDetail/
  // closeItemDetail and zoomFrame, which zooms it out of the card. Takes the item directly as a parameter
  // rather than looking it up via a getter inside the @Builder - a getter
  // call from inside a @Builder is what was actually producing the blank
  // black screen (the caller already has the item in hand from the same
  // find() it used to decide whether to show this view at all, so this
  // also avoids a redundant second lookup).
  // Pinch and pan sit on the preview area, not here - see itemDetailView.
  @Builder
  zoomableImage(src: string, ratio: number) {
    Image(src)
      .width('100%')
      .constraintSize({ maxHeight: '65%' })
      .objectFit(ImageFit.Contain)
      .borderRadius(20)
      .scale({ x: this.imageZoomScale, y: this.imageZoomScale })
      .translate({ x: this.imageOffsetX, y: this.imageOffsetY })
      .zIndex(1)
      .onAreaChange((_old: Area, area: Area) => { this.notePictureFrame(area, ratio); })
  }

  // The one-column preview's picture: at the place the zoom's flying picture
  // lands on (detailPicturePlace), so the two are the same picture in the same
  // place when one hands over to the other. Hidden while the picture flies.
  @Builder
  placedImage(src: string, place: ZoomRect, ratio: number) {
    Image(src)
      .position({ x: place.x, y: place.y })
      .width(place.w)
      .height(place.h)
      .objectFit(ImageFit.Contain)
      .borderRadius(20)
      .opacity(this.itemZoom.flying ? 0 : 1)
      .scale({ x: this.imageZoomScale, y: this.imageZoomScale })
      .translate({ x: this.imageOffsetX, y: this.imageOffsetY })
      .zIndex(1)
      .onAreaChange((_old: Area, area: Area) => { this.notePictureFrame(area, ratio); })
  }

  // A picture's time-and-device line goes while the picture is zoomed in:
  // it sat under the picture and, once the picture grew over it, read as
  // text printed across the middle of the image.
  // A little above 1x, so the spring's overshoot on its way back from under
  // 1x doesn't flicker it.
  private pictureBylineOpacity(): number {
    return this.imageZoomScale > BYLINE_HIDE_ZOOM ? 0 : 1;
  }

  private zoomView(): ZoomView {
    return { scale: this.imageZoomScale, x: this.imageOffsetX, y: this.imageOffsetY };
  }

  private showZoom(view: ZoomView): void {
    this.imageZoomScale = view.scale;
    this.imageOffsetX = view.x;
    this.imageOffsetY = view.y;
  }

  private resetZoom(): void {
    this.cancelSettle();
    this.stopZoomSpring();
    this.pictureFingers = 0;
    this.showZoom(restingZoom());
  }

  // The picture's box in the gesture area (its parent), from layout only, so
  // its own scale and translate don't move it.
  private notePictureFrame(area: Area, ratio: number): void {
    this.pictureZoom.setFrame(Number(area.position.x), Number(area.position.y), Number(area.width), Number(area.height), ratio);
  }

  // Counts the fingers, so the picture springs back only once the last one
  // lifts (the gestures' own ends can come with a finger still down). A finger
  // that lands mid-spring stops it where the picture is.
  //
  // The spring waits SETTLE_GRACE_MS: when two fingers pinch close together
  // the screen can merge them, reporting both lifted and one landing again
  // in quick succession, and the picture shouldn't spring back in that gap.
  private pictureTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.cancelSettle();
      if (this.pictureFingers === 0) {
        this.stopZoomSpring();
        this.pictureZoom.begin();
      }
      this.pictureFingers++;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pictureFingers = Math.max(0, this.pictureFingers - 1);
      if (this.pictureFingers === 0 && !this.itemZoom.closing) {
        this.cancelSettle();
        this.settleTimer = setTimeout(() => {
          this.settleTimer = -1;
          this.settleZoom();
        }, SETTLE_GRACE_MS);
      }
    }
  }

  private cancelSettle(): void {
    if (this.settleTimer === -1) return;
    clearTimeout(this.settleTimer);
    this.settleTimer = -1;
  }

  private pinchStart(event: GestureEvent): void {
    this.pictureZoom.pinchStart(this.zoomView(), event.scale, event.pinchCenterX, event.pinchCenterY);
  }

  // Once the preview closes, a pinch or pan still going would zoom the picture
  // flying back to its card, which already starts from where it is on screen.
  private pinchUpdate(event: GestureEvent): void {
    if (this.itemZoom.closing) return;
    const view: ZoomView | null = this.pictureZoom.pinchUpdate(event.scale, event.pinchCenterX, event.pinchCenterY);
    if (view !== null) this.showZoom(view);
  }

  private pinchEnd(): void {
    this.pictureZoom.pinchEnd(this.zoomView());
  }

  private panStart(): void {
    this.pictureZoom.panStart(this.zoomView());
  }

  private panUpdate(event: GestureEvent): void {
    if (this.itemZoom.closing) return;
    const view: ZoomView | null = this.pictureZoom.panUpdate(this.zoomView(), event.offsetX, event.offsetY);
    if (view !== null) this.showZoom(view);
  }

  // The last finger is up: the picture springs back within limits, frame by
  // frame, so what is stored is always what is on screen.
  private settleZoom(): void {
    const from: ZoomView = this.zoomView();
    const to: ZoomView = this.pictureZoom.settle(from);
    if (sameZoom(from, to)) return;
    this.stopZoomSpring();
    if (this.reduceMotion) {
      this.showZoom(to);
      return;
    }
    const spring: AnimatorResult = this.getUIContext().createAnimator({
      duration: SPRING_MS, easing: 'linear', delay: 0, fill: 'forwards', direction: 'normal', iterations: 1, begin: 0, end: 1
    });
    spring.onFrame = (p: number) => { this.showZoom(lerpZoom(from, to, springAt(p * SPRING_MS / 1000))); };
    spring.onFinish = () => {
      this.showZoom(to);
      this.zoomSpring = null;
    };
    this.zoomSpring = spring;
    spring.play();
  }

  private stopZoomSpring(): void {
    if (this.zoomSpring === null) return;
    const spring: AnimatorResult = this.zoomSpring;
    this.zoomSpring = null;
    spring.onFinish = () => {};
    spring.cancel();
  }

  // The back button and Copy/Share live in the HDS title bar (see
  // syncedPageMap's 'itemDetail' branch and detailTitleBar), which floats
  // over this content - the top padding below is what keeps the content's
  // resting position clear of it. NOTE: systemMaterial is declared on
  // CommonMethod (common.d.ts:22642), so it applies to ANY component, and
  // is inert only when the app-level MaterialState is DISABLE or
  // uiMaterial.isImmersiveMaterialSupported() is false.
  @Builder
  itemDetailView(item: SyncedItem) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.isPictureItem(item) && !this.isSplitLayout()) {
        // Placed, not centred by a Column: where the picture is must be known
        // before it is laid out, for the zoom's picture to fly to it.
        Stack({ alignContent: Alignment.TopStart }) {
          this.placedImage(this.pictureSrc(item), this.detailPicturePlace(item), this.pictureRatio(item))
          Text(this.bylineText(item))
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
            .textAlign(TextAlign.Center)
            // Only the fade animates: set before width and position, so a
            // resize moves the line with the picture instead of sliding it.
            .opacity(this.pictureBylineOpacity())
            .animation({ duration: BYLINE_FADE_MS })
            .width(Math.max(0, this.syncedPaneWidthVp - 2 * PICTURE_SIDE_VP))
            .position({ x: PICTURE_SIDE_VP, y: this.detailPicturePlace(item).y + this.detailPicturePlace(item).h + 16 })
        }
        .width('100%')
        .height('100%')
        .onTouch((event: TouchEvent) => { this.pictureTouch(event); })
        // A different picture, or another layout: never with this one's zoom.
        .onDisAppear(() => { this.resetZoom(); })
        // On the whole preview, not the picture: a small picture left no room
        // for two fingers on it. Parallel - pinching while drifting sideways
        // is one gesture to the user, not two.
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PinchGesture()
              .onActionStart((event: GestureEvent) => { this.pinchStart(event); })
              .onActionUpdate((event: GestureEvent) => { this.pinchUpdate(event); })
              .onActionEnd(() => { this.pinchEnd(); })
              .onActionCancel(() => { this.pinchEnd(); }),
            PanGesture()
              .onActionStart(() => { this.panStart(); })
              .onActionUpdate((event: GestureEvent) => { this.panUpdate(event); })
          )
        )
      } else if (this.isPictureItem(item)) {
        Column({ space: 16 }) {
          this.zoomableImage(this.pictureSrc(item), this.pictureRatio(item))
          Text(this.bylineText(item)).fontSize(12).fontColor($r('sys.color.font_secondary'))
            .opacity(this.pictureBylineOpacity())
            .animation({ duration: BYLINE_FADE_MS })
        }
        .width('100%')
        .height('100%')
        // Room for the floating title bar above and the tab pill below.
        // Padding is fine here: an image preview doesn't scroll.
        .padding({ left: 20, right: 20, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
        .justifyContent(FlexAlign.Center)
        .onTouch((event: TouchEvent) => { this.pictureTouch(event); })
        // A different picture, or another layout: never with this one's zoom.
        .onDisAppear(() => { this.resetZoom(); })
        // On the whole preview, not the picture: a small picture left no room
        // for two fingers on it. Parallel - pinching while drifting sideways
        // is one gesture to the user, not two.
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PinchGesture()
              .onActionStart((event: GestureEvent) => { this.pinchStart(event); })
              .onActionUpdate((event: GestureEvent) => { this.pinchUpdate(event); })
              .onActionEnd(() => { this.pinchEnd(); })
              .onActionCancel(() => { this.pinchEnd(); }),
            PanGesture()
              .onActionStart(() => { this.panStart(); })
              .onActionUpdate((event: GestureEvent) => { this.panUpdate(event); })
          )
        )
      } else if (item.type === 'file') {
        this.fileDetailView(item)
      } else {
        // The Scroll fills the whole screen and the clearance goes on the
        // content INSIDE it - same fix as the Synced list. With the padding
        // on a container around the Scroll (as before), the Scroll's
        // viewport stopped at the bars, so text was cut off at their edge
        // instead of scrolling underneath the title bar and tab pill.
        Scroll(this.detailScroller) {
          Column({ space: 16 }) {
            Text(item.content).fontSize(16).fontColor($r('sys.color.font_primary')).copyOption(CopyOptions.LocalDevice)
            Text(this.bylineText(item)).fontSize(12).fontColor($r('sys.color.font_secondary'))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 20, right: 20, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
        // Scroll defaults to EdgeEffect.None - every other scrollable here
        // bounces, so the preview felt dead without this.
        .edgeEffect(EdgeEffect.Spring)      }
    }
    .width('100%')
    .height('100%')
    // Reverted the immersive-material backdrop experiment: systemMaterial
    // is meant to sit behind a simple leaf component (a button, a tab bar)
    // per every official example - wrapping real foreground content
    // (Image/Text/Scroll) in it directly isn't the documented pattern and
    // was actually washing the content out. A flat dark surface is the
    // correct backdrop for a full-bleed content viewer - and per Huawei's
    // "如何实现沉浸式页面" FAQ, THIS is the component whose background
    // should actually extend behind the status bar (the black backdrop
    // bleeds all the way up, matching a real full-bleed image viewer).
    // Follows the theme instead of a hardcoded black. A fixed black
    // backdrop meant that in light mode the page animated white -> grey ->
    // black as it opened, and the frosted title bar's colorInvert had to
    // swing its label from dark to light mid-transition, which read as the
    // nav text "failing to invert". With a themed surface the detail view
    // starts the same colour family as the page behind it, so the material
    // and its labels stay put.
    // Plain - no bottom glow on the full-bleed preview.
    .backgroundColor($r('sys.color.background_primary'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .transition(TransitionEffect.OPACITY)
  }


  // The zoom by its key. zoomFrame reads it through this, not as a parameter:
  // a @Builder's parameters are passed by value, so a change to one made by
  // the open's animateTo never reached the view, and it stayed on the card.
  private zoomOf(key: string): ZoomMorph {
    return key === 'device' ? this.deviceZoom : this.itemZoom;
  }

  // A card's zoom into its full view (see ZoomMorph): the full view, laid out
  // at the page's size and scaled down onto the card, cut to a rounded shape
  // that is the card's at the start and the page's at the end, so its text
  // grows with it instead of being uncovered; the card's picture of itself
  // over it, fading out as the view's own content fades in; and a picture
  // card's picture, flying from the card to the view's place for it (both
  // fitted the same way, so it is one picture moving, not two crossfading).
  // At rest - open, or a card that could not be measured - it is just the
  // full view.
  @Builder
  zoomFrame(key: string, item: SyncedItem | null, deviceId: string, fill: ResourceColor) {
    Stack({ alignContent: Alignment.TopStart }) {
      // The page is see-through (a DIALOG destination, so the list stays on
      // screen behind it), and so are its touches: a long press on the
      // preview's text reached the card under it and dragged that, so text
      // could not be selected. Under everything it shows, this stops them
      // while it is open - the preview's own content is above it and still
      // gets them - and lets them through while it closes (see
      // ZoomMorph.closing).
      Column()
        .width('100%')
        .height('100%')
        .hitTestBehavior(this.zoomOf(key).closing ? HitTestMode.None : HitTestMode.Block)
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          if (item !== null) {
            this.itemDetailView(item)
          } else {
            this.deviceDetailView(deviceId)
          }
        }
        .width(this.zoomOf(key).moving ? this.zoomOf(key).pageW : '100%')
        .height(this.zoomOf(key).moving ? this.zoomOf(key).pageH : '100%')
        .opacity(this.zoomOf(key).fade)
        // A picture's preview stays put (its picture is the one flying);
        // anything else rides on the card's top while the zoom is small.
        .translate({ y: item !== null && this.isPictureItem(item) ? 0 : contentShift(this.zoomOf(key)) })
        // A picture card's own surface, under its footer's picture of itself:
        // that picture has no background, and without this the card would
        // take the page's colour the moment it is tapped (black in dark mode,
        // solid with card transparency on).
        if (item !== null && this.zoomOf(key).moving && this.isPictureItem(item)) {
          Column()
            .position({ x: 0, y: 0 })
            .width(this.zoomOf(key).card.w / startScale(this.zoomOf(key)))
            .height(this.zoomOf(key).card.h / startScale(this.zoomOf(key)))
            .backgroundColor(this.cardFillFor(item.id))
            .opacity(this.zoomOf(key).cover)
            .hitTestBehavior(HitTestMode.Transparent)
        }
        // Only while it moves: at rest the view's own content is all there is,
        // and a see-through picture left over it kept its text from being
        // selected.
        if (this.zoomOf(key).moving && this.zoomOf(key).snapVersion > 0 && this.zoomShots.has(key)) {
          Image(this.zoomShots.get(key) as imageKit.PixelMap)
            .objectFit(ImageFit.Fill)
            .position({ x: this.zoomOf(key).part.x / startScale(this.zoomOf(key)), y: this.zoomOf(key).part.y / startScale(this.zoomOf(key)) })
            .width(this.zoomOf(key).part.w / startScale(this.zoomOf(key)))
            .height(this.zoomOf(key).part.h / startScale(this.zoomOf(key)))
            .opacity(this.zoomOf(key).cover)
            .hitTestBehavior(HitTestMode.Transparent)
        }
      }
      .width(this.zoomOf(key).moving ? this.zoomOf(key).pageW : '100%')
      .height(this.zoomOf(key).moving ? zoomHeight(this.zoomOf(key)) : '100%')
      .backgroundColor(fill)
      .borderRadius(this.zoomOf(key).active ? zoomRadius(this.zoomOf(key)) : 0)
      .clip(true)
      .scale({ x: zoomScale(this.zoomOf(key)), y: zoomScale(this.zoomOf(key)), centerX: 0, centerY: 0 })
      .offset({ x: lerp(this.zoomOf(key).card.x, 0, this.zoomOf(key).p), y: lerp(this.zoomOf(key).card.y, 0, this.zoomOf(key).p) })
      .opacity(this.zoomOf(key).vanish ? this.zoomOf(key).p : 1)
      // Only while the zoom moves, like the card's picture of itself: nothing
      // may be left over the preview at rest, where it would take its touches
      // (pinch, pan). Its first frames on the way back show the card's
      // picture of its picture (under it) while it decodes again.
      if (item !== null && this.zoomOf(key).moving && this.isPictureItem(item)) {
        Stack() {
          // The card's picture as it was on screen, under the decoded one,
          // for the frames before that is ready.
          if (this.zoomOf(key).snapVersion > 0 && this.zoomShots.has(`${key}Pic`)) {
            Image(this.zoomShots.get(`${key}Pic`) as imageKit.PixelMap)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
          }
          Image(this.pictureSrc(item))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        }
        .position({ x: lerp(this.zoomOf(key).picFrom.x, this.zoomOf(key).picTo.x, this.zoomOf(key).p), y: lerp(this.zoomOf(key).picFrom.y, this.zoomOf(key).picTo.y, this.zoomOf(key).p) })
        .width(lerp(this.zoomOf(key).picFrom.w, this.zoomOf(key).picTo.w, this.zoomOf(key).p))
        .height(lerp(this.zoomOf(key).picFrom.h, this.zoomOf(key).picTo.h, this.zoomOf(key).p))
        .borderRadius(lerp(this.zoomOf(key).picRadiusFrom, 20, this.zoomOf(key).p))
        .clip(true)
        // A pinch or pan while it flies in zooms the hidden preview picture;
        // shown here too, so the zoom answers at once rather than after the
        // landing. The offset is in vp of the landed picture, so it is only
        // exact once this copy lands, where the two match and hand over.
        .scale({ x: this.imageZoomScale, y: this.imageZoomScale })
        .translate({ x: this.imageOffsetX, y: this.imageOffsetY })
        .opacity(this.zoomOf(key).flying ? 1 : 0)
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .opacity(this.zoomOf(key).shown)
    // Closing, it takes no touches: they go to the list under it.
    .hitTestBehavior(this.zoomOf(key).closing ? HitTestMode.None : HitTestMode.Default)
  }

  // Height of the HDS title bar in HdsNavDestinationTitleMode.MINI (fixed
  // at 56vp per the enum's own doc), BELOW the status bar. Content starts
  // this far down (plus topInsetVp) at rest and scrolls up underneath it.
  // The parsed payload of a 'file' item, or null if it does not parse.
  private filePayloadOf(item: SyncedItem): FilePayload | null {
    try {
      return JSON.parse(item.content) as FilePayload;
    } catch (e) {
      return null;
    }
  }

  // Where a file's bytes are stored, or '' while they have not arrived (or
  // for an empty file, which has nothing to show).
  private fileLocalPath(item: SyncedItem): string {
    const payload: FilePayload | null = this.filePayloadOf(item);
    const fileStore: FileStore | null = this.fileStore;
    if (payload === null || fileStore === null || payload.FileSize === 0 || !fileStore.exists(payload.FileHash)) return '';
    return fileStore.getPath(payload.FileHash);
  }

  // The start of a text file, read once per file (a build of the preview runs
  // whenever anything on the page changes).
  private textPreviewCache: Map<string, string> = new Map<string, string>();

  private textPreviewOf(item: SyncedItem, path: string): string {
    const key: string = item.id;
    const cached: string | undefined = this.textPreviewCache.get(key);
    if (cached !== undefined) return cached;
    const text: string = readTextHead(path);
    this.textPreviewCache.set(key, text);
    return text;
  }

  // A file in the preview, whatever its type: a PDF as itself, a text file as
  // its start, anything else as a card with its name, size and what can be
  // done with it. The title bar's Open hands it to another app.
  @Builder
  fileDetailView(item: SyncedItem) {
    // Built again when the file's bytes come (see fileDetailItems).
    ForEach(this.fileDetailItems(item), (shown: SyncedItem) => {
      this.fileDetailBody(shown)
    }, (shown: SyncedItem) => this.fileDetailKey(shown))
  }

  @Builder
  fileDetailBody(item: SyncedItem) {
    if (this.isArriving(item)) {
      this.fileInfoCard(item)
    } else if (PDF_KIT_PRESENT && filePreviewKindOf(safeFileName((this.filePayloadOf(item)?.FileName) ?? '', 'file')) === 'pdf' && this.fileLocalPath(item) !== '') {
      PdfPreviewPane({ filePath: this.fileLocalPath(item) })
        .width('100%')
        .height('100%')
        .padding({ top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
    } else if (filePreviewKindOf(safeFileName((this.filePayloadOf(item)?.FileName) ?? '', 'file')) === 'text' && this.fileLocalPath(item) !== '') {
      Scroll(this.detailScroller) {
        Column({ space: 16 }) {
          Text(this.textPreviewOf(item, this.fileLocalPath(item)))
            .fontSize(14)
            .fontColor($r('sys.color.font_primary'))
            .copyOption(CopyOptions.LocalDevice)
          if ((this.filePayloadOf(item)?.FileSize ?? 0) > TEXT_PREVIEW_MAX_BYTES) {
            Text($r('app.string.file_preview_truncated')).fontSize(12).fontColor($r('sys.color.font_secondary'))
          }
          Text(this.bylineText(item)).fontSize(12).fontColor($r('sys.color.font_secondary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 20, right: 20, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .edgeEffect(EdgeEffect.Spring)
    } else {
      this.fileInfoCard(item)
    }
  }

  // A file's transfer bar (see stack/TransferBar.ets), on its card or in the
  // opened item. Only drawn where isArriving is true, so the state is there.
  @Builder
  transferBar(item: SyncedItem, detail: boolean, fontSize: number) {
    TransferBar({
      state: this.transferStateOf(item) as TransferState,
      detail: detail,
      fill: this.colorWithAlpha(themeFor(this.accentTheme).color, 0.85),
      track: this.colorWithAlpha(themeFor(this.accentTheme).color, 0.18),
      fontSize: fontSize,
      reduceMotion: this.reduceMotion,
    })
  }

  @Builder
  fileInfoCard(item: SyncedItem) {
    Column({ space: 14 }) {
      this.typeChip(item, 72)
      Text(safeFileName((this.filePayloadOf(item)?.FileName) ?? '', 'file'))
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
      Text(formatFileSize(this.filePayloadOf(item)?.FileSize ?? 0))
        .fontSize(13)
        .fontColor($r('sys.color.font_secondary'))
      if (this.isArriving(item)) {
        // Arriving: the bar, with "124 of 290 MB" at its right end.
        Column() {
          this.transferBar(item, true, 13)
        }
        .width('80%')
        .constraintSize({ maxWidth: 320 })
        .padding({ top: 4, bottom: 4 })
      } else if (this.fileLocalPath(item) !== '') {
        Button() {
          iconLabel({ icon: $r('sys.symbol.arrow_right_up_and_square'), label: $r('app.string.action_open'), color: $r('sys.color.font_on_primary') })
        }
        .height(40)
        .backgroundColor(this.accent())
        .onClick(() => { tapHaptic(); void this.openFileWithSystem(item); })
        Button() {
          iconLabel({ icon: $r('sys.symbol.square_and_arrow_down'), label: $r('app.string.action_save_file'), color: $r('sys.color.font_secondary') })
        }
        .height(40)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .onClick(() => { tapHaptic(); void this.saveFileToDocuments(item); })
      } else if ((this.filePayloadOf(item)?.FileSize ?? 0) > 0) {
        // Listed before its bytes arrived (from history, say): nothing to
        // show or open yet.
        Text($r('app.string.toast_file_not_downloaded'))
          .fontSize(13)
          .fontColor($r('sys.color.font_secondary'))
          .textAlign(TextAlign.Center)
      }
      Text(this.bylineText(item)).fontSize(12).fontColor($r('sys.color.font_secondary'))
    }
    .width('100%')
    .height('100%')
    .padding({ left: 24, right: 24, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  // A stored file's copy under its real name, as a URI (see FileStore.namedCopy):
  // what Share and Open hand to the system, so they carry the name the sender
  // gave the file rather than its hash. Null if it can't be made.
  private async namedFileUri(payload: FilePayload): Promise<string | null> {
    const fileStore: FileStore | null = this.fileStore;
    if (fileStore === null) return null;
    const path: string | null = await fileStore.namedCopy(payload.FileHash, safeFileName(payload.FileName, 'file'));
    return path === null ? null : fileUri.getUriFromPath(path);
  }

  private readonly TITLE_BAR_HEIGHT: number = 56;
  // What a scrollable reserves at the bottom for the navigation is
  // tabPillClearance(), and for the Synced list with its paste dock
  // syncedBottomClearance() (see ShellLayout).
  // On top of that, the Me tab and its sub-screens end with some air: the pill's
  // clearance alone left their last card touching it.
  private readonly ME_END_GAP: number = 28;

  // The soft theme-colour glow along the bottom of every page (except the
  // preview): the accent at the screen edge fading out well above the
  // Synced tab's Paste button, the same height on every page so it doesn't
  // jump between tabs. Set as the page container's linearGradient, which
  // draws over its backgroundColor and under its content; the containers
  // all expandSafeArea to the full screen, so the stops are fractions of
  // the window height. An empty colour list is no gradient at all.
  //
  // An attribute rather than a .background(builder) layer for the same
  // reason as cardFill - the layer version kept its old colour after a
  // theme switch and ignored the on/off switch.
  private bottomGlow(): LinearGradientOptions {
    if (!this.bottomGlowOn) {
      return { colors: [] };
    }
    const glowHeight: number = this.bottomInsetVp + GLOW_HEIGHT_ABOVE_INSET;
    const fraction: number = this.windowHeightVp > 0 ? Math.min(1, glowHeight / this.windowHeightVp) : 0.55;
    const accent: Resource = themeFor(this.accentTheme).color;
    // Fades to the accent at zero alpha rather than plain transparent
    // (black at zero alpha), which would grey the mid-tones in light mode.
    const colors: Array<[ResourceColor, number]> = [[this.colorWithAlpha(accent, 0), 0]];
    // Strongest right at the screen's bottom edge and still growing as it
    // gets there (smoothstep held flat over the last stretch, so the glow
    // seemed to start above the edge), easing into nothing at the top so
    // there's no visible line where it ends: (1 - t)^2 (1 + t). t is 1 at
    // the glow's top, 0 at the screen's bottom edge.
    for (let i = GLOW_STOPS; i >= 0; i--) {
      const t: number = i / GLOW_STOPS;
      const strength: number = (1 - t) * (1 - t) * (1 + t);
      colors.push([this.colorWithAlpha(accent, GLOW_OPACITY * strength), 1 - fraction * t]);
    }
    return { direction: GradientDirection.Bottom, colors: colors };
  }

  // Every page's title bar is the HDS (UIDesignKit) system title bar with
  // ScrollEffectType.GRADIENT_BLUR, replacing the old hand-built frosted
  // "glass" Row. Per the HdsNavigation reference, GRADIENT_BLUR "gradually
  // intensifies or lessens across the screen, featuring soft, seamless
  // edges" and is the type recommended for non-immersive list pages - the
  // blur is strongest behind the status bar and fades out below the title
  // instead of stopping at a hard frosted edge. enableScrollEffect makes it
  // fade in as content actually scrolls underneath (driven by the page's
  // bindToScrollable scroller) rather than sitting over an empty page.
  //
  // systemMaterialEffect ADAPTIVE lets the system apply immersive material
  // to the bar's own back/menu buttons where the device supports it.
  //
  // These return plain option objects rather than being @Builders: the
  // title bar is data handed to HdsNavDestination.titleBar(), and a method
  // (not a local variable) is how a builder body is allowed to compute it.
  // subTitle is the optional small line under the title (undefined = none).
  private hdsTitleBar(title: ResourceStr, isRoot: boolean, menu: HdsNavigationMenuItemOptions[],
    subTitle?: ResourceStr): HdsNavigationTitleBarOptions {
    return {
      // Every destination ignores the top safe area so content can scroll up
      // behind the status bar - without this the title bar followed it and
      // drew its title and menu on top of the clock and battery (seen
      // on-device). With it, the bar's content sits below the status bar
      // while its blur still reaches the top of the screen.
      avoidLayoutSafeArea: true,
      style: {
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
        },
      },
      content: {
        title: {
          mainTitle: title,
          subTitle: subTitle,
          mainTitleSize: isRoot ? TitleSize.TITLE_ML : TitleSize.TITLE_S,
        },
        menu: { value: menu },
      },
    };
  }

  // Synced tab: one menu icon that flips between list and grid. It shows
  // the layout you'd switch TO, the usual convention for a two-state view
  // toggle. viewMode, the title and subtitle and the chip slot are passed in
  // (read at the call site) so the title bar re-evaluates when they change.
  // Under the bar's title sit the device chips when there is a choice
  // (chipsInBar); the slot object is the same one on every rebuild.
  private syncedTitleBar(viewMode: string, title: ResourceStr, subTitle: ResourceStr,
    chips: TitleBarSlot<DeviceChipsParams> | null): HdsNavigationTitleBarOptions {
    const toGrid: boolean = viewMode === 'list';
    const options: HdsNavigationTitleBarOptions = this.hdsTitleBar(title, true, [{
      content: {
        label: toGrid ? $r('app.string.synced_view_grid') : $r('app.string.synced_view_list'),
        icon: toGrid ? $r('sys.symbol.square_grid_2x2') : $r('sys.symbol.list_bullet'),
        action: () => {
          tapHaptic();
          this.syncedViewMode = toGrid ? 'waterfall' : 'list';
          void this.deviceSettings.setSyncedViewMode(getContext(this) as common.UIAbilityContext, this.syncedViewMode);
        },
      },
    }], subTitle);
    return chips === null ? options : withBottomSlot(options, chips.bottom);
  }

  // Pair a device's title, the Discoverability select at its right end, and
  // the Nearby | This device switch under it.
  private pairingTitleBar(): HdsNavigationTitleBarOptions {
    let options: HdsNavigationTitleBarOptions = this.hdsTitleBar($r('app.string.me_qr_scan'), false, []);
    if (this.pairingBarStack !== null) options = withStack(options, this.pairingBarStack);
    return this.pairingSlot === null ? options : withBottomSlot(options, this.pairingSlot.bottom);
  }

  // Synced's title: the device it is narrowed to, else Synced.
  private syncedTitle(): ResourceStr {
    const filterId: string = this.activeDeviceFilter();
    if (filterId === ALL_DEVICES) return $r('app.string.tab_synced');
    return this.sourceLabelFor(filterId);
  }

  // Under it: whether that device is online, else how many devices are
  // connected, as Android and iOS say under their Synced title.
  private syncedSubtitle(): ResourceStr {
    const filterId: string = this.activeDeviceFilter();
    if (filterId !== ALL_DEVICES && filterId !== this.ownDeviceId) {
      return this.deviceOnline(filterId) ? $r('app.string.device_online') : $r('app.string.device_offline');
    }
    return this.connectedCount === 0
      ? $r('app.string.devices_none_connected')
      : this.countStr($r('app.plural.devices_connected_count'), this.connectedCount);
  }

  // Item preview: Copy for text, Share for every type, and Open (left of
  // Share) for files - the same split itemActionMenu's long-press menu
  // uses - then Delete, last, for every type. Open is files-only because
  // openFileWithSystem hands the system a stored file; an 'image' item is
  // only base64 in memory. copyItemContent is deliberately text-only
  // (copying an image's raw base64, or a file's JSON descriptor, as literal
  // text was a real, already-fixed bug). Delete is an easy stray tap on a
  // full-bleed preview, which is why confirmDeleteItem asks first.
  private detailTitleBar(itemId: string): HdsNavigationTitleBarOptions {
    const item: SyncedItem | undefined = this.syncedItems.find(i => i.id === itemId);
    if (item === undefined) return this.hdsTitleBar('', false, []);
    const deleteButton: HdsNavigationMenuItemOptions = {
      content: {
        label: $r('app.string.action_delete'),
        icon: $r('sys.symbol.trash'),
        action: () => { tapHaptic(); this.confirmDeleteItem(item); },
      },
    };
    const share: HdsNavigationMenuItemOptions = {
      content: {
        label: $r('app.string.action_share'),
        icon: $r('sys.symbol.share'),
        action: () => { tapHaptic(); void this.shareItem(item); },
      },
    };
    if (item.type === 'text') {
      return this.hdsTitleBar('', false, [{
        content: {
          label: $r('app.string.action_copy'),
          icon: $r('sys.symbol.rectangle_on_rectangle'),
          action: () => { tapHaptic(); this.copyItemContent(item); },
        },
      }, share, deleteButton]);
    }
    if (item.type === 'file' || item.type === 'image') {
      return this.hdsTitleBar('', false, [{
        content: {
          label: $r('app.string.action_open'),
          icon: $r('sys.symbol.arrow_right_up_and_square'),
          action: () => { tapHaptic(); void this.openFileWithSystem(item); },
        },
      }, share, deleteButton]);
    }
    return this.hdsTitleBar('', false, [share, deleteButton]);
  }

  // Wraps the list and the item-detail view as two NavDestinations on their
  // own stack, rather than the plain if/else-driven @State toggle this used
  // to be. Two reasons this had to change, both confirmed against Huawei's
  // own docs while investigating why the detail view's back button never
  // showed immersive material:
  // 1. Consistency: every screen's chrome comes from the destination's own
  //    title bar (now the HDS one - see hdsTitleBar), instead of each
  //    screen positioning its own floating button with its own offsets.
  // 2. geometryTransition (the "一镜到底" shared-element morph the list card
  //    and detail view relied on before the zoom replaced it) is ONLY supported between two
  //    NavDestinations - a transition between Navigation's NavBar and a
  //    NavDestination is explicitly NOT supported by the system
  //    (arkts-navigation-faq). Since the back button has to live in a real
  //    NavDestination for immersive material to work, the list side of the
  //    animation has to be a NavDestination too, not plain NavBar content,
  //    or the shared-element morph would just stop working.
  // HdsNavigation rather than plain Navigation: per the HdsNavDestination
  // reference, an HdsNavDestination only has routing and its HDS title bar
  // behaviour when hosted by an HdsNavigation - on its own it degrades to a
  // plain container.
  @Builder
  syncedTab() {
    if (this.isSplitLayout()) {
      this.syncedSplitTab()
    } else {
      this.syncedOneColumnTab()
    }
  }

  // The cards on the left, the preview on the right: a Navigation in Split
  // mode. The cards (list or grid) are its navigation bar; the preview is its
  // one route, so a tap only changes what the preview shows - nothing is
  // pushed or popped. The divider can be dragged within the range below. The
  // one-column layout is syncedOneColumnTab.
  @Builder
  syncedSplitTab() {
    HdsNavigation(this.syncedSplitStack) {
      this.syncedListContent(true)
    }
    .titleBar(this.syncedTitleBar(this.syncedViewMode, this.syncedTitle(), this.syncedSubtitle(),
      this.deviceFilter.slotFor(true, this.chipsInBar())))
    .titleMode(HdsNavigationTitleMode.MINI)
    .bindToScrollable([this.syncedListScroller, this.syncedFlowScroller])
    .hideBackButton(true)
    .mode(NavigationMode.Split)
    .navBarPosition(NavBarPosition.Start)
    .navBarWidth(this.splitPaneWidthVp(SYNCED_CARDS_PANE_FRACTION))
    .navBarWidthRange(this.splitPaneRange())
    .minContentWidth(SPLIT_PANE_MIN_VP)
    .navDestination(this.syncedSplitPageMap)
    .width('100%')
    .height('100%')
  }

  @Builder
  syncedSplitPageMap(name: string) {
    if (name === 'splitPreview') {
      HdsNavDestination() {
        this.syncedPreviewPane()
      }
      .titleBar(this.detailTitleBar(this.previewItem()?.id ?? ''))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.detailScroller])
      // The only route of its stack: nothing to go back to.
      .hideBackButton(true)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    }
  }

  // What the split's preview pane shows: the selected item, else the newest,
  // else a note that there is nothing to preview.
  //
  // The item goes through a ForEach of one, keyed by what the preview depends
  // on (see previewKey), not into the builder directly: a builder is handed
  // its argument once, when the branch it is in is built, so selecting another
  // item changed nothing in the pane - the branch (an `if` that stays true)
  // was never rebuilt. A ForEach re-reads its array, and a new key replaces
  // the old child with a new one.
  @Builder
  syncedPreviewPane() {
    Stack() {
      ForEach(this.previewItems(), (item: SyncedItem) => {
        this.itemDetailView(item)
      }, (item: SyncedItem) => this.previewKey(item))
      if (this.previewItem() === undefined) {
        this.emptyState($r('app.string.synced_preview_none_title'), $r('app.media.ic_empty_synced'))
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  syncedOneColumnTab() {
    HdsNavigation(this.syncedNavStack) {
      // Intentionally empty - hideNavBar means this NavBar content is
      // never actually shown. 'syncedList' (pushed in aboutToAppear) is
      // the real home screen; see syncedPageMap below.
    }
    .hideNavBar(true)
    .navDestination(this.syncedPageMap)
    .width('100%')
    .height('100%')
    // Not shifted down by topInsetVp (an earlier fix here was reverted) -
    // per Huawei's own "如何实现沉浸式页面" FAQ, the correct pattern for a
    // fullscreen window (EntryAbility.ets's setWindowLayoutFullScreen) is
    // NOT to shift a whole container away from the status bar - it's to
    // let it draw there, and apply expandSafeArea selectively to whichever
    // specific component's background/content should bleed through, while
    // readable elements (titles, buttons) use their own topInsetVp-based
    // padding/margin to stay clear. Shifting the whole Navigation fixed
    // clipping but also blocked every child from ever reaching the status
    // bar at all, including the scrollable content that's supposed to
    // extend behind it - see syncedListContent for the per-component split
    // this replaced it with.
  }


  @Builder
  syncedPageMap(name: string) {
    if (name === 'syncedList') {
      HdsNavDestination() {
        this.syncedListContent(false)
      }
      // syncedViewMode is read here, in the attribute expression itself, so
      // the title bar (and its list/grid icon) re-evaluates when it flips.
      .titleBar(this.syncedTitleBar(this.syncedViewMode, this.syncedTitle(), this.syncedSubtitle(),
        this.deviceFilter.slotFor(false, this.chipsInBar())))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      // Both scrollers: only one of List/WaterFlow exists at a time, and
      // whichever is showing drives the blur.
      .bindToScrollable([this.syncedListScroller, this.syncedFlowScroller])
      .hideBackButton(true)
      // Checked the SDK's own common.d.ts/nav_destination.d.ts directly
      // (the doc site wasn't loading) - expandSafeArea (used below, on
      // syncedListContent's Stack) only extends where content is allowed
      // to DRAW; it never changes what a component is LAID OUT/measured
      // against. ignoreLayoutSafeArea is the one that actually grows the
      // LAYOUT box - the declaration's own comment names List/Grid/
      // WaterFlow/Swiper/Tabs by name as the scrollable components this
      // matters for, which is exactly the symptom here (grid content
      // overlapping/spilling because its container's real layout size
      // was smaller than what was visible).
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      // Behind an open item preview the list stays on screen ('itemDetail' is
      // a DIALOG destination, below) and goes blurred and a little darker -
      // never faded: its opacity stays 1. Set on the destination rather than
      // on syncedListContent so its title bar and the paste dock go soft with
      // it, instead of their labels showing sharp around the preview's own
      // bar while the card morphs. blur() takes px (common.d.ts:19055 names
      // no unit, and ArkUI's foreground blur radius is px), hence vp2px, so
      // it looks the same at every density. brightness() is 1 for unchanged
      // and lower for darker (common.d.ts:19192).
      .blur(this.getUIContext().vp2px(DETAIL_BACKDROP_BLUR_VP) * this.detailBackdrop)
      .brightness(1 - (1 - DETAIL_BACKDROP_BRIGHTNESS) * this.detailBackdrop)
    } else if (name === 'itemDetail') {
      HdsNavDestination() {
        // Through a ForEach of one keyed by the item, not straight into the
        // builder (see syncedPreviewPane): a card tapped while the last one is
        // still closing gets this same page back, and a builder keeps the item
        // it was first handed - the new card opened showing the old one.
        ForEach(this.detailItems(), (item: SyncedItem) => {
          this.zoomFrame('item', item, '', $r('sys.color.background_primary'))
        }, (item: SyncedItem) => item.id)
      }
      .titleBar(this.detailTitleBar(this.selectedItemId))
      // Its title bar is there from the tap, all at once (no slide), and goes
      // the moment it closes, as the page stops taking touches (see
      // ZoomMorph.closing).
      .hideTitleBar(this.itemZoom.closing, false)
      // Closing, the page lets touches through to the list (open, zoomFrame's
      // bottom layer stops them).
      .hitTestBehavior(this.itemZoom.closing ? HitTestMode.None : HitTestMode.Default)
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.detailScroller])
      // The HDS bar's own back button, rather than a custom one. Its tap
      // and the system back gesture both land in onBackPressed below
      // (deliberately no backIcon.action as well - the HDS reference
      // advises against setting both), so either one goes through the
      // animateTo-wrapped pop in closeItemDetail instead of a plain
      // default pop that would skip the zoom.
      .hideBackButton(false)
      .onBackPressed(() => { this.closeItemDetail(); return true; })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      // DIALOG, not the default STANDARD. Pushing a STANDARD destination hides
      // the one below it straight away, and this push has its own transition
      // turned off (see openItemDetail), so the list vanished the instant a
      // card was tapped and the card morphed over a blank page - and over the
      // same blank page on the way back. A DIALOG destination is transparent
      // and leaves the page below on screen (nav_destination.d.ts:214,
      // NavDestinationMode.DIALOG: "Stack operations do not affect the
      // visibility of underlying NavDestination components"); HdsNavDestination
      // takes the same mode (@hms.hds.hdsBaseComponent.d.ets:2578). The list
      // underneath is blurred and dimmed instead (detailBackdrop). DIALOG's
      // own system transition (API 13+) never plays: the push and pop pass
      // false. Being DIALOG also means the list gets no onShown/onHidden, and
      // nothing here listens for them.
      // The page stays transparent; what covers the list once the zoom ends
      // is zoomFrame's opaque surface, the card grown to full screen. Making
      // that see-through would take away the shape that zooms, and leave the
      // text, picture and PDF previews over the cards.
      .mode(NavDestinationMode.DIALOG)
      .backgroundColor(Color.Transparent)
    }
  }

  // Approximate height of the floating title-row + paste-button card
  // (measured by eye, not queried from the framework - a Stack overlay
  // has no built-in way to ask its sibling for its rendered size). Used
  // as top clearance for the list/grid below so the first item starts
  // visibly below the card on load; scrolling still passes items behind
  // it afterward since it's a Stack overlay, not normal Column flow. This
  // is on top of topInsetVp (added at each use site below) since the
  // header row now starts after the status bar, not at y=0.
  // Top clearance for the Synced scrollables: enough that the first card
  // rests below the floating title bar while still scrolling up behind it.
  private syncedTopClearance(): number {
    const chips: number = this.chipsInBar() ? DEVICE_CHIPS_SLOT_HEIGHT : 0;
    return this.topInsetVp + this.TITLE_BAR_HEIGHT + chips + 8;
  }

  // The paste action, docked directly above the floating tab pill so it
  // reads as part of the bottom navigation cluster rather than as content.
  //
  // Always present, not conditional on pendingChange: HarmonyOS will not
  // let an app read the clipboard silently, so this button is the ONLY way
  // to push what's on this device - hiding it whenever the app hadn't
  // already noticed a change meant the one manual escape hatch vanished
  // exactly when someone would reach for it. pendingChange now only
  // controls emphasis.
  //
  // PasteButton is a system security component: its label and icon come
  // from a fixed system enum and are localized by the system (hence 粘贴
  // on a Chinese-locale device), so the surrounding capsule - not the
  // button - is what carries the immersive material.
  // Sits INSIDE the Synced content Stack as an ordinary bottom-aligned
  // child - deliberately NOT a full-screen overlay mounted beside Tabs.
  // As an overlay the security component's click was rejected outright:
  // onClick never fired at all (verified with logging), regardless of
  // hitTestBehavior or whether the frosted wrapper was present. Ordinary
  // content flow is the arrangement PasteButton accepts.
  //
  // Always present, not conditional on pendingChange: HarmonyOS will not
  // let an app read the clipboard silently, so this button is the ONLY way
  // to push what's on this device - hiding it whenever the app hadn't
  // already noticed a change removed the one manual escape hatch exactly
  // when someone would reach for it.
  @Builder
  pasteDock() {
    // The hint sits ABOVE the Paste pill, not beside it, so Paste stays centred
    // in its pane whether or not the hint shows.
    Column({ space: 8 }) {
      // The "Point out new copies" hint lives on the capsule, never on
      // PasteButton itself: a security component's look must not change at
      // runtime or its tap can come back TEMPORARY_AUTHORIZATION_FAILED.
      if (this.pendingChange) {
        // Its own solid pill: the dock Row's systemMaterial doesn't render
        // in page content (per Huawei's 开启沉浸光感 guide, generic
        // components only get material in title bars and the bottom tab
        // bar), so without a background this label sat bare over the cards.
        // Points at Paste, which is what sends it.
        Row({ space: 6 }) {
          Text($r('app.string.synced_new_item'))
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_on_primary'))
          SymbolGlyph($r('sys.symbol.arrow_down'))
            .fontSize(14)
            .fontColor([$r('sys.color.font_on_primary')])
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .borderRadius(18)
        .backgroundColor(this.accent())
        .shadow(ShadowStyle.OUTER_DEFAULT_SM)
      }
      Row() {
      // Paste and the file picker in one pill of liquid glass: the dock Row's
      // material does not render here (see above), so the glass is a GlassPill
      // under them, sized to them. Solid where the device has no material, or
      // a bare pair of buttons would let the cards behind show through.
      Stack() {
      if (this.immersiveSupported && this.pasteDockWidth > 0) {
        GlassPill({ pillWidth: this.pasteDockWidth, pillHeight: this.pasteDockHeight })
      }
      Row({ space: 6 }) {
        // In the theme colour rather than the system blue. Its text is white
        // in light mode and black in dark mode, where the theme colours are
        // light (white on them is under 3:1).
        PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
          .backgroundColor(this.accent())
          .fontColor($r('app.color.on_accent'))
          .iconColor($r('app.color.on_accent'))
          .onClick((event: ClickEvent, result: PasteButtonOnClickResult) => { tapHaptic(); void this.onPasteButtonClick(result); })
        // A file or a photo from the system file picker, beside Paste as on Android
        // and iOS: synced like a share (see pickAndSyncFiles). An ordinary button -
        // the picker needs no security component. The "new item" hint above still
        // points at Paste.
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.folder'))
            .fontSize(18)
            .fontColor([this.accent()])
        }
        // As tall as the Paste capsule beside it.
        .width(34)
        .height(34)
        .backgroundColor(this.accentTint())
        .accessibilityText($r('app.string.pick_files'))
        .onClick(() => { tapHaptic(); void this.pickAndSyncFiles(); })
      }
      .padding(6)
      .borderRadius(24)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.immersiveSupported ? Color.Transparent : $r('sys.color.comp_background_primary'))
      .shadow(this.immersiveSupported ? undefined : ShadowStyle.OUTER_DEFAULT_SM)
      .onAreaChange((_old: Area, area: Area) => {
        this.pasteDockWidth = Number(area.width);
        this.pasteDockHeight = Number(area.height);
      })
      }
      }
      .padding(14)
      .borderRadius(34)
      .alignItems(VerticalAlign.Center)
      .systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.REGULAR,
        applyShadow: true,
        colorInvert: true,
        materialColor: $r('sys.color.comp_background_primary'),
      }))
    }
    .alignItems(HorizontalAlign.Center)
    .margin({ bottom: this.bottomInsetVp + this.tabPillClearance() + 10 })
  }

  // Empty states - a mark on a soft accent disc and a short headline,
  // centered, rather than a stray line of small gray text on a blank screen.
  @Builder
  emptyMark(headline: ResourceStr, art: Resource) {
    Column({ space: 16 }) {
      Stack() {
        Image(art)
          .width(34)
          .height(34)
      }
      .width(72)
      .height(72)
      .borderRadius(36)
      .backgroundColor(this.accentTint())
      Text(headline)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font_primary'))
        .textAlign(TextAlign.Center)
    }
  }

  @Builder
  emptyState(headline: ResourceStr, art: Resource) {
    Column() {
      this.emptyMark(headline, art)
    }
    // Fills its container and centers, rather than sizing to its own text:
    // as a bare-height child of a TopStart-aligned Stack it was landing at
    // the very top of the screen, tucked up behind the floating title bar.
    .width('100%')
    .height('100%')
    .padding({ left: 32, right: 32, top: this.topInsetVp, bottom: this.bottomInsetVp + this.tabPillClearance() })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }

  // Stack, not Column: the title row + paste-button card float as an
  // overlay ON TOP of the list/grid (last child = top z-order in a Stack)
  // rather than being laid out above it in the document flow - that's
  // what lets scrolled content pass visibly behind them, the same way the
  // floating tab-bar pill already does via Tabs' barOverlap.
  @Builder
  syncedListContent(split: boolean) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.filteredSyncedItems().length === 0) {
        this.emptyState($r('app.string.synced_empty_title'), $r('app.media.ic_empty_synced'))
      } else if (this.syncedViewMode === 'list') {
        List({ space: 10, scroller: this.syncedListScroller }) {
          // The "Files & media" section, across every lane: a group with only
          // a header takes a whole row of a multi-lane list. Inside the List,
          // so the content offsets and the title bar's blur treat it as content.
          if (this.filesShown()) {
            ListItemGroup({ header: this.filesSection() }) {
            }
            .width('100%')
            .clip(false)
          }
          ForEach(this.syncedRows(), (row: StackRow<SyncedItem>) => {
            ListItem() { this.syncedListRow(row.front) }
              .id(this.rowDomId(row.front.id))
              .zIndex(this.revealFrontId === row.front.id ? 2 : 0)
              .translate(this.revealTranslate(row.front.id))
              .scale(this.revealScale(row.front.id))
              .opacity(this.revealOpacity(row.front.id))
              .onAreaChange(() => { this.revealRowShown(row.front.id); })
              .transition(this.rowTransition(row.front.id))
          }, (row: StackRow<SyncedItem>) => this.syncedItemKey(row.front))
        }
        .width('100%')
        .height('100%')
        .padding({ left: SYNCED_LIST_GUTTER_VP, right: SYNCED_LIST_GUTTER_VP })
        // Items are clipped to the whole box, not inside the side padding, so the
        // Files & media strip's tiles slide out to the window's edge (FilesSection).
        .clipContent(ContentClipMode.BOUNDARY)
        // As many lanes as the list's own width allows with each lane between
        // these two widths (the lanes(LengthConstrain) form of the OS List
        // API): one on a phone, several on a tablet, and each card stays wide
        // enough to show a good stretch of its text. It follows the List's
        // width, not the window's, so the same list is right inside a split
        // pane too.
        .lanes({ minLength: SYNCED_LIST_LANE_MIN_VP, maxLength: SYNCED_LIST_LANE_MAX_VP }, 10)
        // contentStartOffset/contentEndOffset, NOT top/bottom padding.
        // A List paints its own background across its full border box but
        // CLIPS its items to the padding box, so padding-based clearance
        // meant items were cut off at a hard edge exactly where the
        // floating bar began instead of sliding underneath it. (Verified
        // on-device: with the list temporarily tinted, the tint reached
        // y=0 behind both bars while the cards still stopped at the bar's
        // edge - so the box was already full-screen and padding was the
        // thing clipping.) These two attributes set the resting offset of
        // the content without clipping, which is exactly the
        // content-under-floating-chrome case they exist for.
        .contentStartOffset(this.syncedTopClearance())
        .contentEndOffset(this.bottomInsetVp + this.syncedBottomClearance())
        // alwaysEnabled: a List only bounces by default once it's taller
        // than the screen, so a short list felt dead.
        .onScrollStart(() => { this.abandonItemClose(); })
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })        // Per Huawei's "如何实现沉浸式页面" FAQ: this is the component whose
        // own background/content should actually draw behind the status
        // bar (unlike the title row below, which stays clear via
        // topInsetVp padding instead) - lets list cards scroll up and
        // remain visible through/behind the status bar area as you scroll,
        // matching how other apps handle this rather than leaving a gap.
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      } else {
        // Same WaterFlow pattern devicesTab uses below - a 2-column grid
        // rather than a single stacked list, per request.
        // Sections: the "Files & media" strip as one full-width item, then the
        // cards in columns (see syncedFlowSections).
        WaterFlow({ scroller: this.syncedFlowScroller, sections: this.syncedFlowSections(split) }) {
          if (this.filesShown()) {
            FlowItem() { this.filesSection() }.width('100%').clip(false)
          }
          ForEach(this.syncedRows(), (row: StackRow<SyncedItem>) => {
            // .width('100%') directly on FlowItem, not just on
            // syncedGridTextCard's own inner Column two levels down - per the
            // official FlowItem reference, FlowItem itself has no
            // component-specific attributes, so its cross-axis box comes
            // entirely from whatever universal attributes are set on it;
            // leaving it unset was what let a FlowItem's actual box drift
            // wider than its column after a reflow (see itemConstraintSize
            // below).
            FlowItem() { this.syncedGridRow(row.front) }.width('100%')
              .id(this.rowDomId(row.front.id))
              .zIndex(this.revealFrontId === row.front.id ? 2 : 0)
              .translate(this.revealTranslate(row.front.id))
              .scale(this.revealScale(row.front.id))
              .opacity(this.revealOpacity(row.front.id))
              .onAreaChange(() => { this.revealRowShown(row.front.id); })
              .transition(this.rowTransition(row.front.id))
          }, (row: StackRow<SyncedItem>) => this.syncedItemKey(row.front))
        }
        .width('100%')
        .height('100%')
        // Two columns on a phone; wider than that, as many as fit at a
        // reasonable card width: set by the cards' section (see
        // syncedGridColumnCount), which the OS uses in place of a template.
        .columnsGap(10)
        .rowsGap(10)
        // Per the official WaterFlow reference: "When the main axis size
        // of a FlowItem changes after it is displayed, WaterFlow clears
        // the affected layout information and recalculates..." - an
        // async-decoding base64 Image (once in the grid cards) is exactly
        // this case, and the resulting reflow was what let a card's box
        // visually bridge into its neighboring column (confirmed via
        // pixel measurement on-device: the columnsGap band between two
        // cards fully vanished exactly where a larger image card sat).
        // itemConstraintSize applies a hard constraintSize to every
        // FlowItem directly (not a nested grandchild), so no single
        // item's post-reflow box can ever exceed this regardless of what
        // its content does. Pictures are the strip's square tiles now, so
        // the cards (8 lines of text at most) and the strip stay well
        // under it.
        .itemConstraintSize({ maxHeight: 840 })
        .padding({ left: SYNCED_LIST_GUTTER_VP, right: SYNCED_LIST_GUTTER_VP })
        // Items are clipped to the whole box, not inside the side padding, so the
        // Files & media strip's tiles slide out to the window's edge (FilesSection).
        .clipContent(ContentClipMode.BOUNDARY)
        // Same contentStartOffset/contentEndOffset treatment as the List
        // branch. An earlier revision claimed these were "List-only" after
        // grepping water_flow.d.ts and finding nothing - that was wrong:
        // WaterFlowAttribute extends ScrollableCommonMethod (water_flow.d.ts:489)
        // and it is ScrollableCommonMethod that declares them
        // (common.d.ts:25367/25382), so WaterFlow inherits both.
        //
        // The workaround that claim produced - vertical padding plus
        // clip(false) - caused cards to flash out of existence at the
        // chrome. A scrollable's viewport IS its content rect (border box
        // minus padding), and items are only PAINTED while they intersect
        // that rect; clip(false) merely removes the clipping rectangle, it
        // does not widen the draw range, so items stopped being drawn
        // exactly at the inner edge of the frosted bar. Dropping the
        // vertical padding makes the content rect equal the border box
        // (the full screen), so items keep painting all the way under the
        // bars, and these two offsets supply the resting clearance instead.
        .contentStartOffset(this.syncedTopClearance())
        .contentEndOffset(this.bottomInsetVp + this.syncedBottomClearance())
        // WaterFlow doesn't default to Spring the way List does - without
        // this the grid view felt visually inconsistent with the list
        // view's bounce feedback at the scroll ends. alwaysEnabled so a
        // grid shorter than the screen still bounces.
        .onScrollStart(() => { this.abandonItemClose(); })
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })        // See the List branch's identical comment above.
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onDisAppear(() => { this.resetFlowSections(split); })
      }

      // The page title and List/Grid toggle live in the HDS title bar
      // (syncedTitleBar); only the paste action is pinned here, bottom
      // aligned above the tab pill. It must stay in this content Stack
      // rather than being an overlay beside Tabs - see pasteDock.
      this.pasteDock()
    }
    // LayoutPolicy.matchParent, not '100%' - per common.d.ts's own note on
    // ignoreLayoutSafeArea: "if its width or height is set to
    // LayoutPolicy.matchParent, both its size AND position will change;
    // otherwise, only its position will change." A percentage width/
    // height wouldn't actually grow when the parent's own safe-area
    // layout box grows - matchParent is what lets this Stack's true size
    // expand into the safe area rather than just being repositioned
    // within its old (too-small) size.
    .width(LayoutPolicy.matchParent)
    .height(LayoutPolicy.matchParent)
    // On the Stack itself, not a nested grandchild - this is the
    // NavDestination's actual direct child, so it's the box that
    // determines how much room the List/WaterFlow and the floating header
    // both have to work with. Mirrors itemDetailView's identical call on
    // its own top-level Stack, the one other NavDestination on this stack
    // confirmed to reach the true screen edges - applying it one level
    // deeper (as it was, only on the List/WaterFlow) left this Stack
    // itself bounded above the true edges, so nothing inside it could
    // ever visually reach past that boundary no matter what padding or
    // z-order the children used.
    //
    // ignoreLayoutSafeArea added alongside expandSafeArea - per the SDK's
    // own doc comment, "ignoreLayoutSafeArea takes effect first, and
    // expandSafeArea takes effect on the basis of the former": the first
    // actually grows this Stack's LAYOUT box (what WaterFlow/List measure
    // their own size against), the second controls what's allowed to
    // DRAW past that box's original edges. Both were needed - expandSafeArea
    // alone left the true layout size unchanged, which is what was letting
    // WaterFlow's masonry math work against a too-small box while content
    // visually painted past it, reading as cards overlapping/spilling off
    // screen.
    // Explicit page background so cards read as cards. comp_background_list_card
    // (what every card uses) is near-white in light mode, and with the page
    // itself defaulting to white too, the cards were white-on-white with no
    // edge at all. background_secondary is the grouped-list backdrop the
    // system pairs with that card token, and both re-resolve per theme, so
    // the pairing holds in dark mode instead of inverting into another
    // same-on-same collision. It is also what the frosted bars sample.
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.syncedPaneWidthVp = Number(newValue.width);
      this.syncedPaneHeightVp = Number(newValue.height);
    })
    .id(SYNCED_PANE_DOM_ID)
  }

  @Builder
  deviceCard(deviceId: string) {
    Row({ space: 12 }) {
      // Device glyph with the status dot badged onto it, rather than a
      // bare dot - tells you WHAT the device is, not just that it exists.
      Stack({ alignContent: Alignment.BottomEnd }) {
        Image($r('app.media.ic_device_desktop'))
          .width(26)
          .height(26)
        Row()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor(this.liveRow(deviceId).connected ? $r('sys.color.confirm') : $r('sys.color.icon_secondary'))
      }
      .width(28)
      .height(28)

      Column({ space: 2 }) {
        // The name it gives itself, else its short id.
        Text(deviceRowTitle(this.liveRow(deviceId)))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT : $r('sys.color.font_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        // Status, then the ONE address the live connection runs over - not
        // the list of every address a peer can be reached at (a LAN IP, a
        // Tailscale IP, a cached one), which buried the line. They are all
        // on the detail screen.
        Text(this.deviceStatusLine(deviceId))
          .fontSize(12)
          .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED
            : this.liveRow(deviceId).connected ? $r('sys.color.confirm') : $r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (!this.liveRow(deviceId).blocked && this.liveRow(deviceId).trusted) {
        // Destructive, so it stays quiet: a tinted secondary surface
        // rather than a filled brand button.
        Button() {
          iconLabel({ icon: $r('sys.symbol.minus_circle'), label: $r('app.string.devices_remove'), color: $r('sys.color.font_secondary') })
        }
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .height(34)
        .onClick(() => { tapHaptic(); void this.untrustDevice(deviceId); })
      }

      // The three dots: block (or unblock) and copy the id.
      // A 48vp tap target with the dots drawn at 32 inside it. (A component's
      // width includes its padding, so the earlier 22 wide with 6 around it drew
      // them at 10 - the card's hardest control to see and to hit.)
      Image(this.liveRow(deviceId).blocked ? $r('app.media.ic_more_on_dark') : $r('app.media.ic_more'))
        .width(48)
        .height(48)
        .padding(8)
        .bindMenu(this.deviceMenuItems(deviceId))
    }
    .width('100%')
    .padding({ left: 14, right: 8, top: 14, bottom: 14 })
    .borderRadius(18)
    // One neutral card surface for every state - the connected case is
    // already carried by the dot and the status line, so tinting the
    // whole card for it as well just made the list noisier. Both tokens
    // re-resolve per theme, which the old hardcoded '#FFFFFF'/'#EAF2FF'
    // pair did not: the device name follows the theme to near-white in
    // dark mode, and against a card frozen at white that was invisible.
    // A blocked device is the one exception: dark gray in either theme.
    .backgroundColor(this.liveRow(deviceId).blocked ? BLOCKED_CARD : this.cardFillFor(this.deviceCardKey(deviceId)))
    .alignItems(VerticalAlign.Center)
    .scale(this.pressScaleFor(this.deviceCardKey(deviceId)))
    // Anywhere on the card opens the device; its own buttons and menu take their taps first.
    .border(this.deviceSelectBorder(deviceId))
    .id(this.deviceCardDomId(deviceId))
    .onTouch((event: TouchEvent) => { this.cardTouch(this.deviceCardKey(deviceId), event); })
    .onClick(() => { if (this.endsLongPress(this.deviceCardKey(deviceId))) return; tapHaptic(); this.openDeviceDetail(deviceId); })
    // The three dots' menu, on a long press of the card as well (the same
    // options as a Synced card's menu).
    .gesture(LongPressGesture({ duration: MENU_LONG_PRESS_MS }).onAction(() => { this.openMenuByLongPress(this.deviceCardKey(deviceId)); }))
    .bindContextMenu(this.menuShownKey === this.deviceCardKey(deviceId), this.deviceContextMenu(deviceId), {
      systemMaterial: this.menuMaterial(),
      hapticFeedbackMode: HapticFeedbackMode.ENABLED,
      aboutToAppear: () => { this.menuCardKey = this.deviceCardKey(deviceId); },
      onDisappear: () => { this.menuShownKey = ''; this.menuClosed(); },
      preview: MenuPreviewMode.IMAGE,
      // Lifted from, and put back at, the card's own size. The default starts
      // at 0.95: right after the system's own long press, which presses the card
      // down first, but this one opens on a card at full size - closing, the
      // preview shrank past the card before it went.
      previewAnimationOptions: { scale: [1.0, 1.1] },
      previewBorderRadius: 18,
      targetSpace: LengthMetrics.vp(12),
    })
  }

  // One device in full - the Devices tab's counterpart of the item preview.
  @Builder
  deviceDetailView(deviceId: string) {
    Scroll(this.deviceDetailScroller) {
      Column({ space: 14 }) {
        // Who it is and where it stands.
        Row({ space: 14 }) {
          Image($r('app.media.ic_device_desktop'))
            .width(36)
            .height(36)
          Column({ space: 3 }) {
            Text(deviceRowTitle(this.liveRow(deviceId)))
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT : $r('sys.color.font_primary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.deviceStatusLine(deviceId))
              .fontSize(13)
              .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED
                : this.liveRow(deviceId).connected ? $r('sys.color.confirm') : $r('sys.color.font_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(16)
        .borderRadius(18)
        .backgroundColor(this.liveRow(deviceId).blocked ? BLOCKED_CARD : this.cardFill())

        // Every address it can be reached at; the one in use is marked.
        Column({ space: 8 }) {
          Text($r('app.string.device_detail_addresses'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED : $r('sys.color.font_secondary'))
          if (this.liveRow(deviceId).addresses.length === 0) {
            Text($r('app.string.device_detail_no_address'))
              .fontSize(13)
              .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED : $r('sys.color.font_secondary'))
          } else {
            // Keyed by the address AND whether it is the one in use, so the
            // marker follows when the connection moves to another address.
            ForEach(this.liveRow(deviceId).addresses, (address: string) => {
              Row({ space: 8 }) {
                Text(address)
                  .fontSize(15)
                  .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT : $r('sys.color.font_primary'))
                  .copyOption(CopyOptions.LocalDevice)
                if (address === this.liveRow(deviceId).connectedAddress) {
                  Text($r('app.string.device_detail_in_use'))
                    .fontSize(11)
                    .fontColor($r('sys.color.confirm'))
                }
              }
              .width('100%')
            }, (address: string) => `${address}|${address === this.liveRow(deviceId).connectedAddress}`)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        .borderRadius(18)
        .backgroundColor(this.liveRow(deviceId).blocked ? BLOCKED_CARD : this.cardFill())

        // The rest of what is known.
        Column({ space: 10 }) {
          Text($r('app.string.device_detail_details'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED : $r('sys.color.font_secondary'))
          this.deviceFact($r('app.string.device_detail_status'), this.deviceStatusLine(deviceId), deviceId)
          this.deviceFact($r('app.string.device_detail_name'),
            this.liveRow(deviceId).name !== null ? (this.liveRow(deviceId).name as string) : this.str($r('app.string.device_detail_name_unknown')), deviceId)
          // From the id, so it is the same on every device that shows it: a
          // name is whatever the device calls itself, a fingerprint cannot be copied.
          this.deviceFact($r('app.string.device_detail_fingerprint'), deviceFingerprint(deviceId), deviceId)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        .borderRadius(18)
        .backgroundColor(this.liveRow(deviceId).blocked ? BLOCKED_CARD : this.cardFill())

        // The actions: the one that fits, then block (or unblock). Wraps, so
        // three icon + text buttons never clip on a narrow phone or pane.
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(10), cross: LengthMetrics.vp(10) } }) {
          if (this.liveRow(deviceId).blocked) {
            Button() {
              iconLabel({ icon: $r('sys.symbol.lock_open'), label: $r('app.string.devices_unblock'), color: $r('sys.color.font_on_primary') })
            }
            .height(40)
            .backgroundColor(this.accent())
            .onClick(() => { tapHaptic(); void this.unblockDevice(deviceId); })
          } else if (this.liveRow(deviceId).trusted) {
            Button() {
              iconLabel({ icon: $r('sys.symbol.minus_circle'), label: $r('app.string.devices_remove'), color: $r('sys.color.font_secondary') })
            }
            .height(40)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .onClick(() => { tapHaptic(); void this.untrustDevice(deviceId); })
          }
          if (!this.liveRow(deviceId).blocked) {
            Button() {
              iconLabel({ icon: $r('sys.symbol.nosign'), label: $r('app.string.devices_block'), color: $r('sys.color.warning') })
            }
            .height(40)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .onClick(() => { tapHaptic(); this.confirmBlockDevice(deviceId); })
          }
        }
        .width('100%')
      }
      .width('100%')
      // No topInsetVp compensation - see pairingScreenContent's comment.
      .padding({ left: 16, right: 16, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.END)))
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // One labelled line of a device's details, the value selectable.
  @Builder
  deviceFact(label: Resource, value: string, deviceId: string) {
    Column({ space: 2 }) {
      Text(label)
        .fontSize(12)
        .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT_MUTED : $r('sys.color.font_secondary'))
      Text(value)
        .fontSize(14)
        .fontColor(this.liveRow(deviceId).blocked ? BLOCKED_TEXT : $r('sys.color.font_primary'))
        .copyOption(CopyOptions.LocalDevice)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  // "Get ClipLink on your other devices": the website's address, a tap opens
  // it in the browser. On the Devices tab, where it
  // comes up that the other device does not have ClipLink yet.
  @Builder
  websiteLinkCard() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text($r('app.string.website_title')).fontSize(14).fontWeight(FontWeight.Medium)
        Text(WEBSITE_HOST).fontSize(13).fontColor(this.accent())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Image($r('app.media.ic_chevron_right')).width(16).height(16)
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(this.cardFill())
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .onClick(() => { tapHaptic(); this.openWebsite(); })
  }

  @Builder
  devicesContent() {
    List({ space: 10, scroller: this.devicesScroller }) {
      // The gaps under the floating title bar and above the tab pill are
      // spacer items, not contentStartOffset/contentEndOffset: with those
      // set, every relayout of the list (any device card changing) made it
      // play a scroll animation from its start offset up toward 0 and back
      // (~0.6 s, y -103 to -3 on a Mate/P60 - measured with onDidScroll),
      // which showed as the whole list scrolling up each time a device
      // updated. The cards still slide under the bars, since the list fills
      // the page. `space` adds 10 after each spacer, hence the - 10.
      ListItem() {
        Row().width('100%').height(this.topInsetVp + this.TITLE_BAR_HEIGHT + 8 - 10)
      }
      if (this.deviceRowIds().length === 0) {
        ListItem() {
          // The mark alone, not this.emptyState - that one fills and centers
          // its container, which inside a ListItem would mean a single row.
          // The website card follows it.
          Column() {
            this.emptyMark($r('app.string.devices_empty'), $r('app.media.ic_empty_devices'))
          }
          .width('100%')
          .padding({ top: 64, bottom: 40 })
        }
      } else {
        ListItem() {
          // Summary line reads as a status, not a stat: the count is the
          // part worth emphasizing, the rest is context.
          Text(this.connectedCount === 0
            ? $r('app.string.devices_none_connected')
            : this.countStr($r('app.plural.devices_connected_count'), this.connectedCount))
            .fontSize(13)
            .fontColor(this.connectedCount > 0 ? $r('sys.color.confirm') : $r('sys.color.font_secondary'))
            .fontWeight(FontWeight.Medium)
            .width('100%')
            .padding({ left: 4, bottom: 2 })
        }
        // Keyed by device id alone, and the card reads its row live
        // (liveRow), so a device connecting, dropping, being named or
        // changing address updates its card in place instead of destroying
        // and recreating the ListItem (the key used to carry all of that).
        // ForEach reuses a node whose key is unchanged without re-running
        // this builder, so the card must not capture the row (that froze it
        // before): it looks it up by id inside its own attribute
        // expressions, which ArkUI re-evaluates in place when
        // receivedBeacons, trustedDevices or connectedCount change.
        ForEach(this.deviceRowIds(), (deviceId: string) => {
          ListItem() { this.deviceCard(deviceId) }
        }, (deviceId: string) => deviceId)
      }
      ListItem() { this.websiteLinkCard() }
      // The matching clearance under the last card, above the tab pill.
      ListItem() {
        Row().width('100%').height(this.bottomInsetVp + this.tabPillClearance() - 10)
      }
    }
    // Single column, not the old 2-column WaterFlow: this list is
    // realistically 1-3 devices, and a masonry grid made each one a
    // cramped half-width tile for no benefit. A full-width row also has
    // space to put the action button beside the device instead of
    // stacked under it.
    .width(LayoutPolicy.matchParent)
    .height(LayoutPolicy.matchParent)
    .padding({ left: 16, right: 16 })
    .onScrollStart(() => { this.abandonDeviceClose(); })
    // Usually only 1-3 devices, so without alwaysEnabled it never bounced.
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })    // See syncedListContent's note - page backdrop the card token pairs with.
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.devicesPaneWidthVp = Number(newValue.width);
      this.devicesPaneHeightVp = Number(newValue.height);
    })
    .id(DEVICES_PANE_DOM_ID)
  }

  // Bottom-right "+" on the Devices tab: the primary thing you come to
  // this tab to do is add a device, and that was previously buried three
  // taps deep under Me > Pairing. Mirrors pasteDock's structure - a
  // full-screen, hit-test-transparent overlay that parks one control in a
  // corner - so it sits above the floating tab pill without absolute
  // positioning.
  @Builder
  addDeviceFab() {
    Column() {
      Button() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(26)
          .fontColor([$r('sys.color.font_on_primary')])
      }
      .type(ButtonType.Circle)
      .width(56)
      .height(56)
      .backgroundColor(this.accent())
      .accessibilityText($r('app.string.devices_add'))
      .onClick(() => { tapHaptic(); setTimeout(() => { this.openPairing(); }, 50); })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.End)
    .padding({ right: this.deviceFabRightVp(), bottom: this.bottomInsetVp + this.tabPillClearance() + 10 })
    // See pasteDock's note on None vs Transparent.
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  devicesPageMap(name: string) {
    if (name === 'devicesMain') {
      HdsNavDestination() {
        this.devicesContent()
      }
      .titleBar(this.hdsTitleBar($r('app.string.tab_devices'), true, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.devicesScroller])
      .hideBackButton(true)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      // Behind an open device the list stays on screen, blurred and dimmed,
      // like the Synced list behind an item (see syncedPageMap).
      .blur(this.getUIContext().vp2px(DETAIL_BACKDROP_BLUR_VP) * this.deviceBackdrop)
      .brightness(1 - (1 - DETAIL_BACKDROP_BRIGHTNESS) * this.deviceBackdrop)
    } else if (name === 'deviceDetail') {
      HdsNavDestination() {
        // Keyed by the device, as the item preview is by its item.
        ForEach([this.openDeviceId], (deviceId: string) => {
          this.zoomFrame('device', null, deviceId, $r('sys.color.background_secondary'))
        }, (deviceId: string) => deviceId)
      }
      .titleBar(this.hdsTitleBar('', false, []))
      .hideTitleBar(this.deviceZoom.closing, false)
      // Closing, the page lets touches through to the list (open, zoomFrame's
      // bottom layer stops them).
      .hitTestBehavior(this.deviceZoom.closing ? HitTestMode.None : HitTestMode.Default)
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.deviceDetailScroller])
      // The HDS bar's own back button, as on the item preview: its tap and the
      // system back gesture both land in onBackPressed (deliberately no
      // backIcon.action as well), so either goes through the same animated pop.
      .hideBackButton(false)
      .onBackPressed(() => { this.closeDeviceDetail(); return true; })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
      // DIALOG, so the device list stays on screen behind the zoom (see the
      // 'itemDetail' destination).
      .mode(NavDestinationMode.DIALOG)
      .backgroundColor(Color.Transparent)
    } else if (name === 'pairing') {
      this.pairingDestination()
    } else if (name === 'autoconnect') {
      this.autoConnectOverPairingDestination()
    }
  }

  // Pair a device, pushed on whichever Devices stack the layout shows (see
  // openPairing). Its own back button and the system back both close it.
  @Builder
  pairingDestination() {
    HdsNavDestination() {
      this.pairingScreenContent()
    }
    .titleBar(this.pairingTitleBar())
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .bindToScrollable([this.nearbyScroller, this.pairingQrScroller])
    .hideBackButton(false)
    .onBackPressed(() => { this.closePairing(); return true; })
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }

  // Auto connect opened from the pairing page's button, over it.
  @Builder
  autoConnectOverPairingDestination() {
    HdsNavDestination() {
      this.autoConnectContent(this.autoConnectPairScroller)
    }
    .titleBar(this.hdsTitleBar($r('app.string.me_auto_connect'), false, []))
    .titleMode(HdsNavDestinationTitleMode.MINI)
    .bindToScrollable([this.autoConnectPairScroller])
    .hideBackButton(false)
    .onBackPressed(() => { this.closeAutoConnectOverPairing(); return true; })
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }

  @Builder
  devicesTab() {
    if (this.isSplitLayout()) {
      this.devicesSplitTab()
    } else {
      this.devicesOneColumnTab()
    }
  }

  // Device cards on the left, the selected device's detail on the right: the
  // Synced split's arrangement (see syncedSplitTab). A tap selects a device
  // and the detail follows; nothing is pushed.
  @Builder
  devicesSplitTab() {
    HdsNavigation(this.devicesSplitStack) {
      this.devicesContent()
    }
    .titleBar(this.hdsTitleBar($r('app.string.tab_devices'), true, []))
    .titleMode(HdsNavigationTitleMode.MINI)
    .bindToScrollable([this.devicesScroller])
    .hideBackButton(true)
    .mode(NavigationMode.Split)
    .navBarPosition(NavBarPosition.Start)
    .navBarWidth(this.splitPaneWidthVp(DEVICES_LIST_PANE_FRACTION))
    .navBarWidthRange(this.splitPaneRange())
    .minContentWidth(SPLIT_PANE_MIN_VP)
    .navDestination(this.devicesSplitPageMap)
    .width('100%')
    .height('100%')
  }

  @Builder
  devicesSplitPageMap(name: string) {
    if (name === 'splitDevice') {
      HdsNavDestination() {
        this.devicesDetailPane()
      }
      .titleBar(this.hdsTitleBar('', false, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.deviceDetailScroller])
      .hideBackButton(true)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    } else if (name === 'pairing') {
      this.pairingDestination()
    } else if (name === 'autoconnect') {
      this.autoConnectOverPairingDestination()
    }
  }

  // The device the split's detail shows: the selected one if it is still
  // listed, else the first in the list; nothing while there are no devices
  // (the list's own empty state says so, once).
  shownDeviceId(): string {
    const ids: string[] = this.deviceRowIds();
    if (this.openDeviceId.length > 0 && ids.includes(this.openDeviceId)) return this.openDeviceId;
    return ids.length > 0 ? ids[0] : '';
  }

  // As syncedPreviewPane: the device goes through a ForEach of one, keyed by its
  // id, so selecting another device builds its detail instead of leaving the
  // first one's on show.
  @Builder
  devicesDetailPane() {
    Stack() {
      ForEach(this.shownDeviceId().length > 0 ? [this.shownDeviceId()] : [], (deviceId: string) => {
        this.deviceDetailView(deviceId)
      }, (deviceId: string) => deviceId)
    }
    .width('100%')
    .height('100%')
  }

  // The outline of the selected device's card in the split. Same rule as the
  // Synced cards (see cardSelectBorder): a constant width, only the colour
  // changes, so selecting never resizes a card.
  deviceSelectBorder(deviceId: string): BorderOptions {
    if (!this.isSplitLayout()) return { width: 0 };
    const color: ResourceColor = this.shownDeviceId() === deviceId ? this.accent() : Color.Transparent;
    return { width: 2, color: color };
  }

  // Where the add-device button sits: the screen's right edge, or in the split
  // the right edge of the device list pane.
  deviceFabRightVp(): number {
    if (!this.isSplitLayout() || this.devicesPaneWidthVp <= 0) return 20;
    return Math.max(20, this.contentWidthVp() - this.devicesPaneWidthVp + 20);
  }

  @Builder
  devicesOneColumnTab() {
    HdsNavigation(this.devicesNavStack) {
    }
    .hideNavBar(true)
    .navDestination(this.devicesPageMap)
    .width('100%')
    .height('100%')
  }

  // Small caption label above a settings group, matching the grouped-list
  // convention (SubHeader-style) instead of every row/card looking equal
  // weight.
  @Builder
  sectionHeader(text: ResourceStr) {
    Text(text)
      .fontSize(13)
      .fontColor($r('sys.color.font_secondary'))
      .fontWeight(FontWeight.Medium)
      .padding({ left: 16, right: 16 })
  }

  // A single row inside a grouped settings card - consistent height/padding
  // and a trailing chevron when it navigates, so every row in the list
  // reads as the same kind of control. One options object for the same
  // reason as settingsSwitchRow: with positional parameters ArkUI passed
  // them by value, so values like "Passcode auto-trust: On" or the Tailscale
  // IP kept showing whatever they were on first render.
  @Builder
  settingsRow(opts: SettingsRowOptions) {
    Row({ space: 12 }) {
        // No .fillColor() here. Image.fillColor only recolors an SVG's
        // FILL, not its STROKE - verified on-device by zooming a rendered
        // icon: the fill-drawn parts tinted correctly while every
        // stroke-drawn part stayed black regardless of the colour passed.
        // Since this icon set is stroke-based line art, colour is baked
        // into the asset instead and light/dark ship as a
        // resources/base + resources/dark qualifier pair.
      if (opts.destructive === true) {
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(20)
          .fontColor([$r('sys.color.warning')])
      } else if (opts.symbol !== undefined) {
        SymbolGlyph(opts.symbol)
          .fontSize(20)
          .fontColor([$r('sys.color.font_primary')])
      } else {
        Image(opts.icon)
          .width(SETTINGS_ICON_VP)
          .height(SETTINGS_ICON_VP)
      }
      Text(opts.title)
        .fontSize(15)
        .fontColor(opts.destructive === true ? $r('sys.color.warning') : $r('sys.color.font_primary'))
        .layoutWeight(1)
      if (opts.value !== '') {
        // Capped so a long value (a device name can be 64 characters)
        // ellipsizes instead of squeezing the title out.
        Text(opts.value).fontSize(15).fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })
      }
      if (opts.navigates) {
        Image($r('app.media.ic_chevron_right'))
          .width(16)
          .height(16)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: SETTINGS_ROW_MIN_VP })
    .padding({ left: 16, right: opts.navigates ? 12 : 16, top: 12, bottom: 12 })
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .onClick(() => { tapHaptic(); opts.onTap(); })
  }

  // Colour theme picker: one swatch per entry in `themes`, the selected one
  // ringed and ticked. Tapping recolours everything that uses accent()
  // straight away (switches, the selected tab, buttons, press highlights).
  @Builder
  themePicker() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Image($r('app.media.ic_settings_palette'))
          .width(SETTINGS_ICON_VP)
          .height(SETTINGS_ICON_VP)
        Text($r('app.string.me_theme')).fontSize(15).fontColor($r('sys.color.font_primary')).layoutWeight(1)
        Text(this.selectedThemeName()).fontSize(15).fontColor($r('sys.color.font_secondary'))
      }
      .width('100%')
      Row() {
        // Key includes the selected state so a swatch's ring/tick actually
        // re-renders when the selection moves (a key-only ForEach reuses the
        // old node - see deviceRows' ForEach for the same issue).
        ForEach(this.themes, (theme: ThemeOption) => {
          Stack() {
            Circle({ width: 34, height: 34 }).fill(theme.color)
            if (theme.key === this.selectedThemeKey()) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(18)
                .fontColor([Color.White])
            }
          }
          .width(44)
          .height(44)
          .borderRadius(22)
          .borderWidth(theme.key === this.selectedThemeKey() ? 2 : 0)
          .borderColor(theme.color)
          .accessibilityText(theme.name)
          .onClick(() => { tapHaptic(); void this.setAccentTheme(theme.key); })
        }, (theme: ThemeOption) => `${theme.key}:${theme.key === this.selectedThemeKey()}`)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
  }

  // How see-through card surfaces are (see cardFill). The API 26
  // immersive-material Slider: like Toggle, Slider gets the material
  // app-wide under ohos.arkui.UIMaterial.state "enable" and treats the
  // systemMaterial argument only as an on-flag (per 组件适配沉浸光感; its
  // light/press feedback needs the default block type and a visible
  // style, both kept here). Updates live while dragging, saves on release.
  @Builder
  cardTransparencyRow() {
    Column({ space: 4 }) {
      Row({ space: 12 }) {
        Image($r('app.media.ic_settings_cards'))
          .width(SETTINGS_ICON_VP)
          .height(SETTINGS_ICON_VP)
        Text($r('app.string.me_card_transparency')).fontSize(15).fontColor($r('sys.color.font_primary')).layoutWeight(1)
        Text(`${Math.round(this.cardTransparency)}%`).fontSize(15).fontColor($r('sys.color.font_secondary'))
      }
      .width('100%')
      Slider({ value: this.cardTransparency, min: 0, max: 100, step: 5 })
        .width('100%')
        .selectedColor(this.accent())
        .systemMaterial(new uiMaterial.ImmersiveMaterial())
        .accessibilityText($r('app.string.me_card_transparency'))
        .onChange((value: number, mode: SliderChangeMode) => {
          this.cardTransparency = value;
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            void this.saveCardTransparency(value);
          }
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 6 })
  }

  // A settings row whose trailing control is an on/off switch.
  //
  // The switch is the API 26 immersive-material Toggle. Per Huawei's
  // "组件适配沉浸光感" guide, ToggleType.Switch already gets it app-wide
  // because module.json5 sets ohos.arkui.UIMaterial.state to "enable", and
  // for a Switch the ImmersiveMaterial passed to systemMaterial is only an
  // on-flag - the component uses its own built-in thumb/shadow parameters,
  // varying by device tier. It's set explicitly anyway so the switch keeps
  // the material style even if the app-level switch is ever changed.
  // No switchStyle/switchPointColor overrides, since those would fight
  // the material's own thumb styling.
  //
  // 36 x 24 vp, as AnyWallet's ToggleRow: the SDK default is 36 x 20, while
  // the system apps' switch measured 36 x 24 on the SGT-AL10.
  @Builder
  settingsSwitchRow(opts: SwitchRowOptions) {
    Row({ space: 12 }) {
      Image(opts.icon)
        .width(SETTINGS_ICON_VP)
        .height(SETTINGS_ICON_VP)
      Text(opts.title)
        .fontSize(15)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: opts.isOn })
        .width(SWITCH_WIDTH_VP)
        .height(SWITCH_HEIGHT_VP)
        .selectedColor(this.accent())
        .systemMaterial(new uiMaterial.ImmersiveMaterial())
        .enabled(opts.enabled ?? true)
        // Without this a screen reader announced every switch as just
        // "switch, on/off" with nothing to tell them apart.
        .accessibilityText(opts.title)
        .onChange((isOn: boolean) => { tapHaptic(); opts.onChange(isOn); })
    }
    .width('100%')
    .constraintSize({ minHeight: SETTINGS_ROW_MIN_VP })
    .padding({ left: 16, right: 12, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }


  // Wraps the Me tab's main screen and every sub-screen as NavDestinations
  // on their own stack - same reasoning as syncedTab/syncedPageMap: a
  // plain Button in ordinary content (which is what subScreenHeader's back
  // button used to be) can never show immersive material, only a real
  // NavDestination title bar can. setMeScreen (above) is what actually
  // drives push/pop on meNavStack; this only renders whichever route is
  // currently on top.
  @Builder
  meTab() {
    HdsNavigation(this.meNavStack) {
      // Intentionally empty - hideNavBar means this is never shown;
      // 'meMain' (pushed in aboutToAppear) is the real home screen.
    }
    .hideNavBar(true)
    .navDestination(this.mePageMap)
    .width('100%')
    .height('100%')
    // Not shifted by topInsetVp - see syncedTab's identical comment.
  }

  // Each branch below is the same shape - a NavDestination with a native
  // string title (a real title bar, so immersive material actually works,
  // per the doc-confirmed restriction above), and system back routed
  // through setMeScreen so it stays in sync with
  // meScreen exactly like the visible back button does. Inlined per
  // screen rather than factored into one shared helper taking the content
  // as a callback parameter - ArkTS's declarative UI syntax only
  // recognizes direct calls to actual @Builder methods inside a @Builder
  // body, not a plain function-typed parameter invoked as a closure
  // ('content()' does not meet UI component syntax was the compiler error
  // that first attempt produced).
  @Builder
  mePageMap(name: string) {
    if (name === 'meMain') {
      HdsNavDestination() {
        this.meMainContent()
      }
      .titleBar(this.hdsTitleBar($r('app.string.tab_me'), true, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.meMainScroller])
      .hideBackButton(true)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    } else if (name === 'autoconnect') {
      // Sub-screens use the HDS bar's own back button. Its tap and the
      // system back gesture both land in onBackPressed, which routes
      // through setMeScreen so meScreen stays in step with the stack.
      HdsNavDestination() {
        this.autoConnectContent(this.autoConnectMeScroller)
      }
      .titleBar(this.hdsTitleBar($r('app.string.me_auto_connect'), false, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.autoConnectMeScroller])
      .hideBackButton(false)
      .onBackPressed(() => { this.setMeScreen('main'); return true; })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    } else if (name === 'network') {
      HdsNavDestination() {
        this.networkScreenContent()
      }
      .titleBar(this.hdsTitleBar($r('app.string.me_tailscale_ip'), false, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.networkScroller])
      .hideBackButton(false)
      .onBackPressed(() => { this.setMeScreen('main'); return true; })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    } else if (name === 'devicename') {
      HdsNavDestination() {
        this.deviceNameScreenContent()
      }
      .titleBar(this.hdsTitleBar($r('app.string.me_device_name'), false, []))
      .titleMode(HdsNavDestinationTitleMode.MINI)
      .bindToScrollable([this.deviceNameScroller])
      .hideBackButton(false)
      .onBackPressed(() => { this.setMeScreen('main'); return true; })
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    }
  }

  // Primary "Me" screen: identity + a real settings list, rows navigating
  // to their OWN separate screens - not one page with everything clumped
  // together. Pairing lives on the Devices tab (its + button).
  @Builder
  meMainContent() {
    if (this.meColumns() > 1) {
      this.meMainColumns()
    } else {
      this.meMainOneColumn()
    }
  }

  // The Me page as one column: every section stacked, in a Scroll. Phones,
  // and any window narrower than the multi-column layout (see meColumns).
  @Builder
  meMainOneColumn() {
      Scroll(this.meMainScroller) {
        Column({ space: 20 }) {
          // No in-flow page title here - "Me" lives in the HDS title bar
          // (see mePageMap), which this content scrolls underneath.
          this.meSectionDevice()
          this.meSectionSync()
          this.meSectionAppearance()
          this.meSectionNetwork()
          this.meSectionData()
        }
        .width('100%')
        // topInsetVp restored - meTab's Navigation is no longer shifted as
        // a whole (see meTab's comment), so "Me" needs its own clearance
        // again to stay readable below the status bar.
        .padding({ left: 16, right: 16, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() + this.ME_END_GAP })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.START)))
      // Per Huawei's "如何实现沉浸式页面" FAQ - this Scroll's own background
      // draws behind the status bar instead of leaving a gap; the "Me"
      // title inside it stays clear via its own topInsetVp padding above.
      .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // One section of the Me page (its header and its card), shared by the
  // one-column and the multi-column layouts.
  @Builder
  meSectionDevice() {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.string.me_section_device'))
      Column() {
        Column({ space: 4 }) {
          // What another device's pairing prompt shows for this one.
          Text($r('app.string.device_fingerprint_label')).fontSize(12).fontColor($r('sys.color.font_secondary'))
          Text(this.ownDeviceId.length > 0 ? deviceFingerprint(this.ownDeviceId) : $r('app.string.me_generating_identity'))
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_primary'))
          if (this.localAddresses.length > 0) {
            Text(this.localAddresses.join('  •  '))
              .fontSize(12)
              .fontColor($r('sys.color.font_secondary'))
              .margin({ top: 6 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        Divider().color($r('sys.color.comp_divider'))
        // What other devices list this one as - see DeviceName.ets.
        this.settingsRow({ title: $r('app.string.me_device_name'), value: this.ownDeviceName() ?? $r('app.string.me_not_set'), navigates: true, icon: $r('app.media.ic_device_phone'), onTap: () => { this.deviceNameInput = this.deviceNameOverride; this.setMeScreen('devicename'); } })
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS_VP)
      .backgroundColor(this.cardFill())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // One section of the Me page (its header and its card), shared by the
  // one-column and the multi-column layouts.
  @Builder
  meSectionSync() {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.string.me_section_sync'))
      Column() {
        this.settingsSwitchRow({
          title: $r('app.string.me_auto_copy_title'),
          isOn: this.autoApply,
          icon: $r('app.media.ic_settings_autocopy'),
          onChange: (isOn: boolean) => { void this.setAutoApply(isOn); },
        })
        Divider().color($r('sys.color.comp_divider'))
        this.settingsSwitchRow({
          title: $r('app.string.me_auto_capture_title'),
          isOn: this.autoCapture,
          icon: $r('app.media.ic_settings_send'),
          onChange: (isOn: boolean) => { void this.setAutoCapture(isOn); },
        })
        Divider().color($r('sys.color.comp_divider'))
        // Android's "Send my clipboard when I open ClipLink" can't be
        // ported as-is (see onPageShow) - this is what HarmonyOS allows.
        this.settingsSwitchRow({
          title: $r('app.string.me_notice_title'),
          isOn: this.noticeOnOpen,
          icon: $r('app.media.ic_settings_notice'),
          onChange: (isOn: boolean) => { void this.setNoticeNewCopies(isOn); },
        })
        Divider().color($r('sys.color.comp_divider'))
        this.settingsSwitchRow({
          title: $r('app.string.me_notify_received_title'),
          isOn: this.notifyReceived,
          icon: $r('app.media.ic_settings_bell'),
          onChange: (isOn: boolean) => { void this.setNotifyReceived(isOn); },
        })
        Divider().color($r('sys.color.comp_divider'))
        this.settingsSwitchRow({
          title: $r('app.string.me_bluetooth_title'),
          isOn: this.bleSwitchOn,
          icon: $r('app.media.ic_settings_bluetooth'),
          onChange: (isOn: boolean) => { void this.setBleFallback(isOn); },
        })
        // No "Keep syncing in the background" (Android's keepAlive): the
        // only continuous-task mode open to apps, multiDeviceConnection,
        // was tried and failed on-device - the system's usage check
        // ("check failed, not use 6") suspended it and froze the app
        // about a minute after leaving it, since a plain TCP link to a
        // PC isn't a HarmonyOS distributed/casting connection.
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS_VP)
      .backgroundColor(this.cardFill())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // One section of the Me page (its header and its card), shared by the
  // one-column and the multi-column layouts.
  @Builder
  meSectionAppearance() {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.string.me_section_appearance'))
      Column() {
        this.themePicker()
        Divider().color($r('sys.color.comp_divider'))
        this.settingsSwitchRow({
          title: $r('app.string.me_bottom_glow_title'),
          isOn: this.bottomGlowOn,
          icon: $r('app.media.ic_settings_glow'),
          onChange: (isOn: boolean) => { void this.setBottomGlow(isOn); },
        })
        Divider().color($r('sys.color.comp_divider'))
        this.cardTransparencyRow()
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS_VP)
      .backgroundColor(this.cardFill())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // Discoverability, picked in place (ui/DiscoverabilitySelect.ets): a row
  // with the eye Windows shows for the same setting.
  @Builder
  discoverabilityRow() {
    Row({ space: 12 }) {
      Image($r('app.media.ic_settings_eye'))
        .width(SETTINGS_ICON_VP)
        .height(SETTINGS_ICON_VP)
      Text($r('app.string.me_discoverability'))
        .fontSize(15)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
      DiscoverabilitySelect({
        mode: this.discoverability,
        accent: this.accent(),
        tint: this.accentTint(),
        onPick: (mode: Discoverability) => { void this.strangers.pickMode(mode); },
      })
    }
    .width('100%')
    .constraintSize({ minHeight: SETTINGS_ROW_MIN_VP })
    .padding({ left: 16, right: 12, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  // One section of the Me page (its header and its card), shared by the
  // one-column and the multi-column layouts.
  @Builder
  meSectionNetwork() {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.string.me_section_network'))
      Column() {
        this.discoverabilityRow()
        Divider().color($r('sys.color.comp_divider'))
        // The passcode's auto-trust, with its switch (identity/AutoConnect.ets).
        this.settingsRow({ title: $r('app.string.me_auto_connect'), value: autoConnectActive(this.autoConnectOn, this.hasPassphrase) ? $r('app.string.common_on') : $r('app.string.common_off'), navigates: true, icon: $r('app.media.ic_settings_passcode'), symbol: $r('sys.symbol.link'), onTap: () => { this.setMeScreen('autoconnect'); } })
        Divider().color($r('sys.color.comp_divider'))
        this.settingsRow({ title: $r('app.string.me_tailscale_ip'), value: this.tailscaleIp.length > 0 ? this.tailscaleIp : $r('app.string.me_not_set'), navigates: true, icon: $r('app.media.ic_settings_network'), onTap: () => { this.setMeScreen('network'); } })
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS_VP)
      .backgroundColor(this.cardFill())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // One section of the Me page (its header and its card), shared by the
  // one-column and the multi-column layouts.
  @Builder
  meSectionData() {
    Column({ space: 8 }) {
      this.sectionHeader($r('app.string.me_section_data'))
      Column() {
        this.settingsRow({ title: $r('app.string.me_clear_history'), value: '', navigates: false, icon: $r('app.media.ic_settings_trash'), onTap: () => { this.confirmClearHistory(); }, destructive: true })
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS_VP)
      .backgroundColor(this.cardFill())
      // The version line, as the footer of the last section (like iOS).
      if (this.appVersionName.length > 0) {
        Text($r('app.string.me_version', this.appVersionName))
          .fontSize(12)
          .fontColor($r('sys.color.font_secondary'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .margin({ top: 12 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // The Me page in several columns on a wide window: the sections laid out as
  // a WaterFlow, each section one item, so a tall section and a short one
  // pack into the columns without gaps. The column count follows the window's
  // width (see meColumns).
  @Builder
  meMainColumns() {
    WaterFlow({ scroller: this.meMainScroller }) {
      FlowItem() { this.meSectionDevice() }.width('100%')
      FlowItem() { this.meSectionSync() }.width('100%')
      FlowItem() { this.meSectionAppearance() }.width('100%')
      FlowItem() { this.meSectionNetwork() }.width('100%')
      FlowItem() { this.meSectionData() }.width('100%')
    }
    .width(LayoutPolicy.matchParent)
    .height(LayoutPolicy.matchParent)
    .columnsTemplate(this.meColumnsTemplate())
    .columnsGap(16)
    .rowsGap(20)
    .padding({ left: 16, right: 16 })
    // Clearance under the floating title bar and over the tab pill, as
    // offsets rather than padding so the sections scroll underneath them (see
    // syncedListContent for why).
    .contentStartOffset(this.topInsetVp + this.TITLE_BAR_HEIGHT + 8)
    .contentEndOffset(this.bottomInsetVp + this.tabPillClearance() + this.ME_END_GAP)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.START)))
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // Pair a device: the view the title bar's switch names (the nearby devices,
  // or this device's QR card) with the other ways to pair floating at the
  // bottom centre. The parts are in ui/pairing; this only hands them the
  // page's state and actions.
  @Builder
  pairingScreenContent() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.pairingView === PAIRING_NEARBY) {
        NearbyList({
          peers: this.nearbyPeers(),
          accent: this.accent(),
          surface: this.cardFill(),
          tint: this.accentTint(),
          topClearance: this.pairingTopClearance(),
          bottomClearance: this.pairingBottomClearance(),
          maxContentWidth: PAIRING_MAX_WIDTH_VP,
          scroller: this.nearbyScroller,
          onPair: (deviceId: string) => { tapHaptic(); this.pairWithNearby(deviceId); },
        })
      } else {
        this.pairingQrView()
      }
      PairingActions({
        accent: this.accent(),
        address: this.pairByAddressInput,
        busy: this.pairingInProgress,
        haptic: () => { tapHaptic(); },
        onScan: () => { void this.scanToPair(); },
        onAddressChange: (value: string) => { this.pairByAddressInput = value; },
        onConnect: (): Promise<void> => this.pairByAddress(),
        onAutoConnect: () => { this.openAutoConnectFromPairing(); },
      })
        .margin({ bottom: this.bottomInsetVp + this.tabPillClearance() + PAIRING_ACTIONS_GAP })
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.END)))
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const width: number = Math.round(Number(newValue.width));
      if (width !== this.pairingWidthVp) this.pairingWidthVp = width;
    })
  }

  // The pairing page's width: the whole content, or the split's right pane.
  @State pairingWidthVp: number = 0;

  // Under the floating title bar and its switch.
  private pairingTopClearance(): number {
    return this.topInsetVp + this.TITLE_BAR_HEIGHT + PAIRING_HEADER_SLOT_HEIGHT + 8;
  }

  // Over the floating buttons, which sit over the tab pill.
  private pairingBottomClearance(): number {
    return this.bottomInsetVp + this.tabPillClearance() + PAIRING_ACTIONS_GAP + PAIRING_ACTIONS_HEIGHT + 16;
  }

  // This device: its QR card, centred. The QR is a link to the website's /pair
  // page with the pairing info in it: the system scanner opens ClipLink, or
  // the website when it is not installed (see networking/PairingLink.ets).
  // Copy still copies the bare info, which is what another device types into
  // its own address field.
  @Builder
  pairingQrView() {
    Scroll(this.pairingQrScroller) {
      Column() {
        PairingQrCard({
          deviceName: this.ownDeviceName() ?? $r('app.string.synced_this_device'),
          link: this.myPairingPayload.length > 0 ? wrapPairingLink(this.myPairingPayload) : '',
          fingerprint: this.ownDeviceId.length > 0 ? deviceFingerprint(this.ownDeviceId) : '',
          compact: pairingQrCompact(this.pairingWidthVp),
          accent: this.accent(),
          tint: this.accentTint(),
          surface: this.cardFill(),
          onCopy: () => { tapHaptic(); void this.copyPairingPayload(); },
          onShare: () => { tapHaptic(); void this.sharePairingLink(); },
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.pairingTopClearance(), bottom: this.pairingBottomClearance() })
      .constraintSize({ maxWidth: PAIRING_QR_MAX_WIDTH_VP })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
  }

  // Auto connect: the passcode's auto-trust with its switch. The page is
  // ui/AutoConnectPage.ets; this hands it the state. One builder for Me's
  // page and the one over pairing, each with its own scroller.
  @Builder
  autoConnectContent(scroller: Scroller) {
    AutoConnectPage({
      switchOn: this.autoConnectOn || this.autoConnectAsking,
      hasPasscode: this.hasPassphrase,
      editing: this.passcodeChanging || this.autoConnectAsking,
      setting: this.settingPassphrase,
      input: this.passphraseInput,
      accent: this.accent(),
      tint: this.accentTint(),
      surface: this.cardFill(),
      topClearance: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8,
      bottomClearance: this.bottomInsetVp + this.tabPillClearance() + this.ME_END_GAP,
      scroller: scroller,
      haptic: () => { tapHaptic(); },
      onToggle: (isOn: boolean) => { this.onAutoConnectToggle(isOn); },
      onInput: (value: string) => { this.passphraseInput = value; },
      onSet: () => { void this.setPassphrase(); },
      onCancel: () => { this.endPasscodeEdit(); },
      onChangePasscode: () => { this.passphraseInput = ''; this.passcodeChanging = true; },
      onClearPasscode: () => { this.confirmClearPassphrase(); },
    })
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.END)))
      .backgroundColor($r('sys.color.background_secondary'))
      .linearGradient(this.bottomGlow())
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // HarmonyOS has no sandboxed way to ask the Tailscale app for this
  // device's own tailnet IP the way the Windows daemon shells out to
  // `tailscale ip -4` - see DeviceSettings.ets. This is the manual
  // substitute: paste it in once (Tailscale's own app shows it), and it
  // gets broadcast in the LAN beacon and the QR/manual pairing payload
  // exactly like Windows's auto-detected one would, so other devices can
  // cache it and reconnect over it once you're off the same LAN.
  // Back header moved to subScreenDestination's .title() - see
  // pairingScreenContent's comment.
  @Builder
  networkScreenContent() {
    Scroll(this.networkScroller) {
      Column({ space: 16 }) {
        Column({ space: 10 }) {
          TextInput({ placeholder: $r('app.string.network_ip_placeholder'), text: this.tailscaleIp })
            .type(InputType.Normal)
            .fontSize(14)
            .enabled(!this.savingTailscaleIp)
            .onChange((value: string) => { this.tailscaleIp = value; })
          Button() {
            iconLabel({
              icon: $r('sys.symbol.checkmark'),
              label: this.savingTailscaleIp ? $r('app.string.common_saving') : $r('app.string.common_save'),
              color: $r('sys.color.font_on_primary'),
            })
          }
          .height(40)
          .backgroundColor(this.accent())
          .enabled(!this.savingTailscaleIp)
          .onClick(() => { tapHaptic(); void this.saveTailscaleIp(); })
        }
        .width('100%')
        .padding(16)
        .borderRadius(SETTINGS_CARD_RADIUS_VP)
        .backgroundColor(this.cardFill())
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      // No topInsetVp compensation - see pairingScreenContent's comment.
      .padding({ left: 16, right: 16, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() + this.ME_END_GAP })
      .constraintSize({ maxWidth: SUB_SCREEN_MAX_WIDTH_VP })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.END)))
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // This device's display name - what other devices' lists, pairing prompts
  // and toasts show for it (see DeviceName.ets). Same shape as the Tailscale
  // IP screen above; the system's name is the placeholder, so leaving the
  // field empty visibly means "use that".
  @Builder
  deviceNameScreenContent() {
    Scroll(this.deviceNameScroller) {
      Column({ space: 16 }) {
        Column({ space: 10 }) {
          TextInput({ placeholder: this.systemDeviceName.length > 0 ? this.systemDeviceName : $r('app.string.me_device_name'), text: this.deviceNameInput })
            .type(InputType.Normal)
            .fontSize(14)
            .enabled(!this.savingDeviceName)
            .onChange((value: string) => { this.deviceNameInput = value; })
          Button() {
            iconLabel({
              icon: $r('sys.symbol.checkmark'),
              label: this.savingDeviceName ? $r('app.string.common_saving') : $r('app.string.common_save'),
              color: $r('sys.color.font_on_primary'),
            })
          }
          .height(40)
          .backgroundColor(this.accent())
          .enabled(!this.savingDeviceName)
          .onClick(() => { tapHaptic(); void this.saveDeviceName(); })
        }
        .width('100%')
        .padding(16)
        .borderRadius(SETTINGS_CARD_RADIUS_VP)
        .backgroundColor(this.cardFill())
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topInsetVp + this.TITLE_BAR_HEIGHT + 8, bottom: this.bottomInsetVp + this.tabPillClearance() + this.ME_END_GAP })
      .constraintSize({ maxWidth: SUB_SCREEN_MAX_WIDTH_VP })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.move(TransitionEdge.END)))
    .backgroundColor($r('sys.color.background_secondary'))
    .linearGradient(this.bottomGlow())
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // The three root tabs. The floating tab bar shows below the sidebar width;
  // beside the sidebar it is hidden and the sidebar's rows switch the tab.
  @Builder
  rootTabs() {
    // The floating bar follows the official API 26.0.0 barFloatingStyle sample
    // (ts-container-tabs, "示例24 TabBar悬浮样式"); Tabs already expands into
    // the bottom safe area by default, so nothing here fights that.
    Tabs({ index: this.currentTabIndex, barPosition: BarPosition.End }) {
      TabContent() { this.syncedTab() }
        .tabBar(rootTabBarStyle(SYNCED_TAB))
      TabContent() { this.devicesTab() }
        .tabBar(rootTabBarStyle(DEVICES_TAB))
      TabContent() { this.meTab() }
        .tabBar(rootTabBarStyle(ME_TAB))
    }
    // Off: a left/right swipe on the Synced tab is claimed by the zoomed
    // image's pan gesture (see zoomableImage) - if Tabs also treated that
    // swipe as "switch tab", the two would fight over the same gesture.
    // Tapping the tab bar itself still switches tabs fine; this only
    // removes the swipe-to-switch shortcut.
    .scrollable(false)
    .barOverlap(true)
    // Hidden beside the sidebar. All three, as AnyWallet found: a zero-height
    // floating bar still drew its glass rim.
    .barHeight(this.sidebarShown() ? 0 : undefined, this.sidebarShown())
    .barWidth(this.sidebarShown() ? 0 : undefined)
    .barFloatingStyle(this.sidebarShown() ? undefined : {
      // Off: on a wide window it slid the pill toward the hand last used,
      // so beside the Synced or Devices split it sat off centre.
      adaptToHandedness: false,
      // No mask: its default fade in the page colour behind the bar covered
      // the bottom glow, so the glow seemed to start above the screen's edge.
      maskColor: Color.Transparent,
      maskHeight: 0,
      // Ultra-thin glass, no shadow, white finger light (see tabBarMaterial);
      // built only where the device renders it.
      systemMaterial: this.immersiveSupported ? tabBarMaterial() : undefined,
    })
    // With the material on, the bar must not get its own background (it
    // would hide the glass); without it the pill is a solid surface.
    .barBackgroundColor(this.immersiveSupported ? undefined : $r('sys.color.comp_background_primary'))
    .width('100%')
    .height('100%')
    .onChange((index: number) => {
      const left: number = this.lastShownTab;
      this.lastShownTab = index;
      this.currentTabIndex = index;
      if (left !== index) this.returnTabToMain(left);
    })
    // Tapping the tab that is already showing, while it is on a sub-screen,
    // goes back to its main screen. (Tapping another tab only switches; the
    // tab left is returned by onChange above.)
    .onTabBarClick((index: number) => {
      if (index === this.lastShownTab) this.returnTabToMain(index, true);
    })
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // On a wide window (see ShellLayout) the sidebar holds the tabs and the
      // devices, and the tab bar is hidden; below that the sidebar is hidden
      // and the floating tab bar is the navigation. Embed: the pages lay out
      // in the width left beside it (contentWidthVp).
      SideBarContainer(SideBarContainerType.Embed) {
        ShellSidebar({
          tab: this.currentTabIndex,
          topInset: this.topInsetVp,
          bottomInset: this.bottomInsetVp,
          choices: this.deviceFilter.choices,
          onTab: (index: number) => { this.selectSidebarTab(index); }
        })
        this.rootTabs()
      }
      .showSideBar(this.sidebarShown())
      .showControlButton(false)
      .sideBarWidth(sidebarWidthVp(this.windowWidthVp))
      .minSideBarWidth(sidebarWidthVp(this.windowWidthVp))
      .maxSideBarWidth(sidebarWidthVp(this.windowWidthVp))
      .minContentWidth(0)
      .autoHide(false)
      .divider({ strokeWidth: 0.5, color: $r('app.color.divider') })
      .width('100%')
      .height('100%')

      // Mounted as a sibling of Tabs, not inside a tab's content: it has to
      // sit above the floating tab pill in z-order and be positioned
      // against the real screen bottom, and only the root Stack spans
      // that. The Devices tab's add button, hidden over Pair a device.
      if (this.currentTabIndex === DEVICES_TAB && !this.pairingOpen) {
        this.addDeviceFab()
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.onboardingShown, this.onboardingContent(),
      onboardingSheetOptions(this.immersiveSupported, this.windowWidthVp >= ONBOARDING_CENTER_MIN_VP, this.onOnboardingWillDismiss))
    // Status bar treatment: removed the old decorative strip entirely
    // instead of trying to fake a blur over it. Per Huawei's own "如何实现
    // 沉浸式页面" FAQ, the correct pattern for a fullscreen window
    // (EntryAbility.ets's setWindowLayoutFullScreen) isn't a separate bar -
    // it's letting the actual scrollable content's own background draw
    // through via expandSafeArea (see syncedListContent/meMainContent/
    // devicesTab/itemDetailView), the same way real apps show list cards
    // or images genuinely visible behind the status bar icons, rather than
    // a flat rectangle pretending to blur nothing behind it.
  }
}
