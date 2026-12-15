# ClipLink for Android

Jetpack Compose + Material 3 Expressive. Speaks the same wire protocol as
`windows/ClipLink/Engine`, `mobile/harmonyos` and `mobile/ios` — same UDP beacon, same TCP handshake,
same encrypted envelopes — so they all interoperate directly. (The iOS port has not been built yet.)

## Build

The Gradle project is in `ClipLink/`; run these from there.

```bash
cd ClipLink
./gradlew :app:assembleDebug
```

For a phone you use every day, or to judge how smooth the app is, build
`./gradlew :app:assembleProfile` instead: release code (R8, not debuggable)
signed with the debug key, so `adb install -r` puts it over an earlier profile
build and keeps the data. A debug build has its own app id,
`io.uaena.cliplink.debug` ("ClipLink Debug" in the launcher), so it installs
beside the profile or release build rather than over it, with its own history,
identity and trusted devices. A debuggable build runs Compose several times slower. On a
120 Hz phone the Synced grid dropped about a third of its frames in a debug
build (90th percentile 30 ms) and none in the profile build (5 ms).

Requires JDK 21 (Android Studio's bundled JBR works) and `ANDROID_HOME` set.
Because this repo lives in a OneDrive-synced folder, `settings.gradle.kts`
redirects build output to `%LOCALAPPDATA%/cliplink-build/ClipLink/app` (not
`%TEMP%`: Android Studio reuses a Gradle daemon started with another TEMP and
would install a stale APK); OneDrive was otherwise opening intermediates
mid-build and failing it with `Unable to delete directory`. The redirect only
engages inside a OneDrive, Dropbox, Google Drive or iCloud folder. Override the
root with `-Pcliplink.buildRoot=<path>`, and note the APK lands under that root,
not `app/build/`.

## First launch

Until the privacy policy is agreed to, ClipLink does nothing: `MainActivity` shows
the first-launch sheet (`ui/onboarding`: welcome, consent, permissions), starts
neither the engine nor the service, and asks for no permission
(`deviceSettings.privacyAgreed`). A share that arrives before then opens ClipLink
instead of sending (`ShareReceiverActivity`). An install from before the sheet sees
it once too. The permissions step asks one row at a time: *Send clipboard on open*,
notifications, and, on Android 17 (API 37) and later, local network access. *Send
clipboard on open* starts off after Agree unless it was chosen before, and the
step's Allow turns it on. After the first launch the permissions are asked at start
as before.

## Things that will surprise you

**Material 3 Expressive is not in the stable Compose BOM.** `material3 1.4.x`
ships zero expressive APIs. `MaterialExpressiveTheme`, `MotionScheme`,
`expressiveLightColorScheme`, `ShortNavigationBar`, `HorizontalFloatingToolbar`
and `ToggleButton` all require `material3 1.5.0-alpha`, pinned here via
`androidx.compose:compose-bom-alpha`. Dropping to the stable BOM removes every
expressive API this UI is built on.

**compileSdk is 37.1, not 37.0.** The alpha Compose artifacts refuse to be
consumed by anything compiled against an older minor API level. `targetSdk`
stays at 37.

**`ACCESS_LOCAL_NETWORK` is mandatory at targetSdk 37.** Local Network
Protections are enforced for apps targeting Android 17. Without the runtime
grant, UDP `sendto` returns `EPERM` and TCP dials to LAN addresses *hang*
rather than fail — so a denial is indistinguishable from "no peers exist"
unless you go looking. Apps targeting SDK 36 or lower must *not* declare it.

**The clipboard can only be read in the foreground.** Since Android 10 an app
may read the clipboard only while it holds focus or is the default IME, and
`addPrimaryClipChangedListener` does not fire for other apps' copies. There is
no Android equivalent of the Windows daemon's silent background capture. The
app therefore offers three honest paths instead:

- automatic capture when ClipLink comes to the foreground (Me → *Send clipboard
  on open*),
- the paste button on the Synced screen,
- a share-sheet target ("ClipLink" in any app's Share menu), so anything can
  be pushed from any app without switching to ClipLink first. Text arrives as
  text; files - one or many, photos included - arrive as files, of any size,
  100 per share (the history's size), tagged as items copied together (`Batch`,
  `core/EntryBatch.kt`). `ShareReceiverActivity` copies
  them into app storage while it still holds the read grant, toasts the
  result and finishes; ClipLink itself never opens.

The first two take a copied file the same way - another app's `content://`
URI only, streamed into app storage, of any size. A copied image up to 4096 px
a side and 6 MB as a PNG goes as an inline PNG, like the other platforms send; a bigger one goes
as the file it is.

Writing to the clipboard is unrestricted, so *receiving* works normally.

**The foreground service is `connectedDevice`, not `dataSync`.** Since Android
15, `dataSync` services share a 6-hour budget per 24 hours and then hard-crash
the app with `RemoteServiceException`. `connectedDevice` is documented for
network connections to external devices and has no time limit — but it
requires the app to hold `CHANGE_WIFI_MULTICAST_STATE` (or one of its
siblings) at runtime, or `startForeground` throws.

## Protocol notes specific to this port

The JCA disagrees with .NET in two places, and both fail *silently* rather
than loudly:

- **Signatures.** `SHA256withECDSA` produces DER; the wire format is raw
  fixed-width `r||s` (IEEE P1363). Without `EcdsaDer`'s conversion, `verify()`
  simply returns false, which reads as "wrong key" rather than "wrong
  encoding".
- **AES-GCM layout.** The JCA appends the tag to the ciphertext; the wire
  format is `nonce(12) || tag(16) || ciphertext`. Getting the order wrong
  throws `AEADBadTagException` on every message, including from a peer
  behaving perfectly.

Both, plus PBKDF2 and the .NET round-trip timestamp format, are covered by
`ClipLink/app/src/test/.../InteropTest.kt`, which runs on the JVM with no device:

```bash
cd ClipLink
./gradlew :app:testDebugUnitTest
```

## Who dials

When two devices hear each other's beacons, only one of them connects: the one
with the **larger** public key (`peer >= own` means "wait to be dialled" in
`ClipLinkEngine.losesTieBreaker`). The comparison is **ordinal** - Kotlin's
`String.compareTo` is over UTF-16 code units, the same as HarmonyOS's JS `<` and
the Windows engine's `string.CompareOrdinal` (which dials when the other key is
smaller, that is, when its own is larger). The Windows daemon used to use the
culture-sensitive `String.CompareTo`, which ICU orders differently for some key
pairs (`'k'` sorts before `'Q'`), so for roughly one pair in six either both
sides dialled or neither did; that is fixed there, and all three now agree. Do
not "match" it by going culture-sensitive here.

The larger key's rule has one exception (`engine/DialFallback.kt`). Trust is
one-sided: a device just trusted here may not trust this one yet, and if its key
is the larger, nobody dials and the pairing request never arrives. So a trusted
device that has not connected 8 s after it was first heard is dialled from here
anyway, and again every 30 s while it stays unconnected. A stranger is never
dialled for its beacon (`engine/BeaconDial.kt`). The same rule is in every
platform's engine: change them together.

## Discoverability

Me → Network → *Discoverability* decides who can find this device and ask to pair:
**On** (the default, and what an unknown stored value means), **When pairing**
(only while the Pair screen is open with the app in front) or **Off**
(`engine/Discoverability.kt`). Hidden only means hidden from strangers: the
broadcast, beacon replies, the handshake and the pairing prompt each ask
`StrangerVisibility.visibleToStrangers()` at the moment they decide, so a change
applies on the next beacon or connection. A hidden device does not broadcast; it
sends its beacon straight to each paired device's last LAN address and saved
address (`engine/HiddenBeacons.kt`), so two hidden devices still find each other.
Pairing started from here (Nearby, a code, an address, a link) works in every mode.

## Staying up when a peer misbehaves

Port 49000 is open to everyone on the network, and the phone has a heap of a
few hundred MB, so what a peer can make the app hold is capped (`net/Limits.kt`):

- **Lines.** No line is read without a cap (`core/LineReader.kt`; `BufferedReader.readLine`
  has none). The handshake - the one thing read before anything is trusted - is
  capped at 8 KB (the real one is under 1.5 KB) and must finish within 10 s in
  total, not per read. A session line is capped at 64 MB; a longer one is read
  and dropped, with a log line, and the link goes on. Anything parsed from a peer
  is parsed with `untrusted { }`, which also catches Errors (a deeply nested JSON
  document overflows org.json's stack, a huge one runs out of memory; neither is
  an `Exception`).
- **Sockets that haven't proved who they are.** At most 8 handshakes run at once
  and a single address gets at most 20 connections per 10 s (`net/ConnectionGate.kt`);
  the rest are closed unread.
- **Coroutines.** Every scope has a `CoroutineExceptionHandler` that logs to the
  Activity log and keeps the process alive; the loops that must keep going
  (reconnecting, accepting connections, housekeeping) catch their own failures
  once per pass. The TCP listener is bound again, with a growing pause, if the
  port is taken or the socket dies, and `ClipLinkEngine.serverFault` says so
  while it is down.
- **Messages.** Each connection hands its messages to one handler through a
  2-slot inbox, and the read loop waits when it is full, so a handler that is slower
  than the network slows the sender through TCP instead of queueing a whole
  file in memory. Any bytes arriving count as the peer being alive (see
  `Liveness`), so a busy handler can't make the heartbeat misfire, and a dead-peer
  watchdog runs apart from the pings, so a blocked write can't hide a dead link.
  The heartbeat intervals and timeouts themselves are unchanged.
- **Inline images and history.** An entry over 36 M characters of content is
  dropped on arrival; one over 12 M characters is not repeated in a history_batch
  (which carries at most 16 M in all, newest first). History is not rebuilt per
  read: see below.
- **history_head.** With two or more entries to send, a connection first sends a
  small `history_head` (the newest entry and the key of every entry in the batch,
  newest first) and then the unchanged history_batch, which can be megabytes. A
  receiver stores and applies the newest at once and shows the stack right away,
  from the count of keys it does not have (`BatchGroups.provisional`); the batch
  then fills the same stack (`complete`). A head that fails the signature or trust
  check is ignored, and builds that do not know the type skip it.
- **Sync v2.** The handshake carries `"Protocol": 2` (unsigned; a peer that strips
  it only forces v1). A connection speaks v2 only when both sides sent 2 or more
  (`PeerLink.isV2`); with an older build nothing above changes. On a v2
  connection a device sends only a `history_head` of `Keys` (newest first, at most
  100), `Times` (Unix ms) and `Deleted` (its 500 newest tombstones), never the
  batch. The receiver applies `Deleted`, works out what it lacks and is not
  already asking another peer for (`SyncManager.ask`, `wantedKeys`), and sends its
  `history_request`s back to back (`splitRequests`): the newest alone (the
  *convenience item*, the only one that goes on the clipboard), then the rest in
  requests of at most 20 keys, newest first. All the answers of one head make one
  stack. A version 1 peer is sent only the newest 25. A peer answers each with one
  `history_batch`, in order; each connection keeps a FIFO of what it asked
  (`SyncState.queue`), and an answer nobody asked for is handled as an older
  peer's. A request unanswered 90 s after it was sent or the answer before it came is dropped (`expireRequests`, run from
  `tidyTransfers`) but stays in the FIFO as an expired marker: its late answer is
  paired with it and stored quietly (no clipboard, no stack, no notification). When
  two peers answer at once, a convenience item that is not newer than the one applied
  in the last 90 s is stored but left off the clipboard (`takeConvenienceSlot`).
  When a connection ends, what it owed is asked of the others from their last heads. A local delete (`SyncManager.deleteEntry`,
  `clearHistory`) sends `delete` to every v2 peer, which tombstones the keys,
  removes the items and never touches its clipboard; deletes received are not sent
  on. All writes to a v2 peer go through one ordered outbox, so a big answer is
  never overtaken by a later small one.
- **Placement.** The Synced list is the blocks of this session first, then
  everything else by timestamp (`BatchGroups.place`, `arrange`): a live item is a
  block of one, a sync is one block with the convenience item in front (a stack
  while closed; opened, its members stay right below it). Blocks are memory only.
  The history's trim spares the convenience item of the last sync
  (`HistoryStore.Arrival`) until the next block arrives or the app restarts.
- **Files.** There is no size limit (a peer without `big-files` in its `Caps` is not offered one over 1 GiB). A received file may not pass the size its
  signed entry says, nor leave less than 256 MB free; at most 8 are received at
  once (4 per peer); a stream that stops getting chunks is dropped after 5 minutes
  (45 s from a peer that paces with `file-ack`), and stray `.tmp` files are deleted
  at start. Blobs are written to a temporary file and renamed, never in place.
- **file-ack.** The handshake names `"Caps":["file-ack","history-100","big-files"]`. When both sides name
  `file-ack`, the receiver sends `file_ack` for every chunk it has written or ignored, and
  the sender keeps at most 8 chunks unacknowledged (`net/AckWindow.kt`), giving a
  stream up after 30 s without an ack.
- **Older peers** (`net/LegacyPeers.kt`). A v2 peer without `history-100` keeps 25 items: its
  head lists at most 25 keys, none at or below the newest of what it deleted here. A peer
  without `big-files` is never offered a file over 1 GiB, which older builds refused and asked
  for again and again.
- **Items copied together.** An entry's optional, unsigned `Batch` {Id, Index,
  Count 2..100} is parsed, stored and relayed (`core/EntryBatch.kt`). A share of
  several items tags them (only the last 100). Live members of a group are
  collected (`engine/IncomingBatches.kt`, `BatchCollector.kt`) until all have
  arrived with their bytes, or 10 s pass with no new one, and then go on the
  clipboard in one write: one `ClipData` with an item per member
  (`ClipboardBridge.applyAll`), unless something newer reached the clipboard
  meanwhile.

## The pairing QR code is a link

The QR code on the Pair screen is a link to the website, `https://cliplink.uaena.io/pair/#<pairing info>` (`net/PairingLink.kt`; the format is in `docs/protocol.md`), so a phone's camera or any scanner app that reads it opens ClipLink if it is installed and the website, with the downloads, if not. `PairingInfo.parse` takes the link or the bare JSON, so the in-app scanner and the pair-by-address box accept both.

- `MainActivity` has an App Link intent filter for `https://cliplink.uaena.io/pair` (`autoVerify`) and is `singleTask`, so a link that arrives while ClipLink is running comes to `onNewIntent` rather than stacking a second window. `ClipLinkApp` shows the Pair screen and starts pairing, as if the code had been scanned in the app; both devices still have to trust each other.
- Android only opens the link in the app without asking when it has verified the site's `/.well-known/assetlinks.json`, which names the package and the **SHA-256 of the certificate that signs the build**. The file names the package `io.uaena.cliplink` and lists SHA-256 fingerprints, among them the debug keystore's and the release key's (the one that signs the APK on the GitHub release). The debug keystore's only helps the profile build: a debug build is `io.uaena.cliplink.debug`, which the file does not name, so its links are never verified. **With Google Play App Signing, what Play delivers is signed with Google's key, not yours: add its SHA-256 (Play Console > Release > Setup > App signing) to `site/.well-known/assetlinks.json` too**, or the Play build is not verified and the link opens the website. Check a device with `adb shell pm get-app-links io.uaena.cliplink`.

## Toasts (snackbars)

A toast is for what the screen doesn't already show: a failure of something the user asked for (a share, a copy - "Couldn't get that ready to share."). A success the UI shows by itself gets none, so the paste button doesn't say "Synced text." - the new card at the top of Synced is the answer - and a paste with nothing on the clipboard, nothing new on it, or one that fails (still starting, couldn't sync) says nothing at all - the failure goes to the log; a device blocked, unblocked or removed, a pairing accepted ("Paired."), the passcode set or cleared, the device name saved, the history cleared, a copy (an item, a device ID - only a failed copy is toasted; Android 13+ also shows its own copy preview), or an item that arrives and is put on the clipboard says nothing either. Saving from the system's own dialog or picker has no toast of its own (there is none on Android). A share from another app (`ShareReceiverActivity`) always says what it did, since ClipLink isn't on screen; one from the file picker (in the app) only does when `ShareOutcome.needsAttention`. Add a toast only if the user couldn't otherwise tell what happened. (The HarmonyOS app follows the same rule.)

## Where things are stored

- **History** is `files/cliplink_history.jsonl`, one entry per line in the
  wire JSON, parsed once into memory and rewritten atomically (temporary file,
  fsync, rename) on each change. It used to be a single SharedPreferences
  string; that is moved to the file the first time it is read, and only then
  removed from SharedPreferences (the identity key, trust store, passcode key and
  deleted-entries store are never touched). A line that can't be parsed costs
  that entry only. The history keeps 100 items and at most a quarter of the heap in characters of
  content, never more than 256 M (`Limits.MAX_STORED_CHARS`; oldest evicted first, never the last one).
  An entry with more than 64 K characters of content (a picture) is kept in a file of its own in
  `files/cliplink_history_content/`, written once, and its line says `"ContentFile":"<name>"` instead,
  so a change rewrites only the small file. A history from before this, all inline, is split on the
  first save.
- **The passcode key** is wrapped with an AES-GCM key in the Android Keystore; a
  plain key from an older build is wrapped when it is first read. If the Keystore
  refuses, the key is stored as before and the log says so.
- **The Tailscale address** must be an IPv4 address: it goes into the
  colon-separated beacon, where a stray `:` would shift every field after it.
  IPv6 would need an encoding the other platforms don't have.
