# ClipLink for iOS

SwiftUI app, **iOS 15+**, built with Xcode 26. Speaks exactly the same wire
protocol as `windows/ClipLink/Engine`, `mobile/android` and `mobile/harmonyos` - same UDP
beacon, same TCP handshake, same encrypted envelopes - so all four
interoperate directly. No servers, no daemon: iOS is a foreground node that
also catches up in the background when iOS lets it.

## Layout

```
mobile/ios/ClipLink/
  ClipLink.xcodeproj
  ClipLink/            app target (SwiftUI UI, AppModel, settings, clipboard, background tasks)
  ClipLinkShare/       Share extension target ("Share → ClipLink" from any app)
  Shared/              compiled into BOTH targets
    Core/              wire protocol, crypto, networking, stores, SyncEngine (no UIKit)
    Platform/          Keychain identity & secrets, App Group storage, item loading
    UI/                small SwiftUI helpers both targets use (DelayedReveal)
  CoreTests/           `swift test` harness for Shared/Core on macOS (not part of the app)
    DaemonHarness/     builds the REAL Windows engine for macOS for interop tests
  ClipLink-Info.plist, ClipLinkShare-Info.plist, *.entitlements
```

## Build & run

Open `ClipLink.xcodeproj`, pick your team under *Signing & Capabilities* for
**both** targets (`ClipLink` and `ClipLinkShare`) - a free Apple ID works - and
run the `ClipLink` scheme. Both targets use the App Group
`group.io.uaena.ClipLink`; Xcode registers it on first signing.

Command line (simulator, no signing team needed):

```bash
xcodebuild -project ClipLink.xcodeproj -scheme ClipLink -destination 'generic/platform=iOS Simulator' build
```

## Tests

```bash
cd CoreTests && swift test
```

Runs on the Mac, no simulator: protocol/crypto interop vectors produced by an
independent implementation (OpenSSL), JSON/timestamp edge cases, and two full
sync engines talking over real sockets (passcode pairing, pairing by address,
text/image/file sync, history catch-up, background refresh rounds).

Against the **actual Windows engine code** (needs the .NET 10 SDK):

```bash
cd CoreTests && DOTNET=/path/to/dotnet ./run-daemon-interop.sh
```

This compiles `windows/ClipLink/Engine` (the engine library the Windows app runs
in-process) for macOS with only platform shims (DPAPI, WinForms clipboard,
ports) and runs the iOS engine against it: passcode pairing in both
tie-breaker directions with and without broadcast, pairing by address from
either side with Accept on both sides (the harness host still takes the old
tray pipe commands), text/image/file both ways, echo suppression, untrust.

## Things that will surprise you

**UDP broadcast needs an Apple entitlement.** iOS blocks sending *and*
receiving broadcast without `com.apple.developer.networking.multicast`, which
needs a paid team and Apple's approval (enforcement "came unstuck" on iOS 15,
so an iOS 15 phone may broadcast anyway). The engine detects this at runtime
and falls back to what every peer already accepts:

- it unicasts its beacon to known addresses and, paced, to every host on the
  Wi-Fi /24 - peers treat a unicast beacon exactly like a broadcast, so the
  ones that should dial us (larger id) do;
- for peers *we* should dial whose address we don't know, it runs a TCP
  identity sweep of port 49000: every acceptor writes its handshake line
  first, so reading it reveals the peer's key (and passcode proof) before we
  write anything - peers we don't want never see us and never register a link.

If you do get the entitlement, add it to `ClipLink.entitlements`; nothing else
changes.

**Outbound dials read before they write.** Every acceptor on every platform
writes its handshake immediately, so an iOS dialer reads the peer's line
first, decides, then answers. On the wire this is indistinguishable from the
usual order, but it means a peer iOS would refuse never gets far enough to
register a one-sided link.

**Windows trims timestamps.** `System.Text.Json` drops trailing fractional
zeros (`.1234500Z` → `.12345Z`) while the signature covers the 7-digit
`ToString("o")` text. iOS verifies the received text first, then the padded
canonical form, and stores whichever verified - so it accepts every Windows
entry and re-relays them in a form Android and HarmonyOS can verify. iOS's own
timestamps force the 7th digit non-zero so Windows can't trim them.

**Clipboard reads.** iOS 15 reads freely (with a "pasted from" banner); iOS
16+ asks "Allow Paste?" per read unless you set *Settings › ClipLink › Paste
from Other Apps › Allow*. The Paste button on the Synced tab is the system
`UIPasteControl` on iOS 16+, which never asks. "Send clipboard on open" only
reads when `changeCount` changed, and never re-sends what ClipLink
itself wrote.

**Background.** No socket survives suspension (TN2277). ClipLink closes
everything cleanly when backgrounded (after finishing in-flight transfers) and
reconnects on open. On top of that - something Android and HarmonyOS can't
do - **Background App Refresh** wakes it a few times a day (iOS decides when)
for a bounded catch-up round, plus a processing task to finish downloads.
Items that arrive in the background land on the clipboard when you next open
the app, unless you copied something else meanwhile.

**Share extension.** Runs the same engine over the same App Group storage and
Keychain identity, so it *is* this iPhone on the network. It sends
immediately; devices it can't reach get the items from history on the next
connection. It takes text, a link, or files of any kind, several at once (it is
offered for up to 100 and sends them all - all the history holds - saying
how many it left out past that). Several items shared at once carry the same
`Batch` (docs/protocol.md, "Items copied together"), so a receiver puts them on
its clipboard in one write. As on the other platforms, whatever the system hands
over as a file - from Files, Photos, Mail - is synced as that file, with its
own bytes and name (a photo arrives as `IMG_0001.HEIC`, say); only an image
with no file behind it (a screenshot being marked up) goes inline as a
picture (past 16 MB of those in one share, the rest go as `Image.png` files),
and text or a link only when nothing else came with it - all of it as one
text, so a caption and the link an app passes beside it both arrive. Files of
any size go; folders are left out, and nothing goes on this device's clipboard.
"Open in ClipLink" from Files sends the file as a file too. The extension's
node is a sender only: it never takes, or asks for, file bytes.

**History sync (version 2).** Both sides announce `Protocol: 2` in the handshake
(not signed: stripping it only forces version 1). When both did, a connection no
longer swaps whole histories: each side sends a `history_head` (the keys of its
history, newest first, with their times, and the keys it deleted), works out
which keys it is missing - leaving out the ones it deleted, the ones it is
already asking another connection for, and the ones older than its 100 newest
- and sends `history_request`s back to back: the newest missing key alone, then
the rest, at most 4 keys to a request (`keysPerRequest`: each answer is one line,
and pictures make those lines large). Each is answered with one
`history_batch`, in order, and all the answers to one head fill ONE stack. Only the first answer's newest new item (the
"convenience item", C) goes on the clipboard, even if it is older than what is
already here; the rest is just added. When several peers connect in one
reconnect, each head asks for its own convenience item, but the clipboard changes
once: a convenience item that is not newer (by its own time) than one that went
there less than 90 s ago is only added to the history (and still leads its
stack, but only the item on the clipboard is spared by the trim). A request
unanswered for 90 s loses its keys but stays in the queue as an expired marker:
its late answer is stored quietly (nothing on the clipboard, no stack) and the
marker leaves with it or with the connection. When a connection closes its keys
are asked of the other connections (as a convenience request only if the closed
one still owed C). With
an older peer (no `Protocol`) nothing changes: head and a batch of the newest
25 items (all an older build keeps), and a batch puts its newest NEW item on
the clipboard. The code is in
`SyncEngine+HistorySync.swift`.

**Where things show.** What arrived since the app started is on top of Synced,
the last arrival first: a live item (or your own copy) is a block of one, a
reconnect is one block - a stack card with C in front, which opens into its
items right under C, above every older card, whatever their timestamps. Below
come all other items by time. Nothing of this is saved: after a restart the
list is the plain timeline. History keeps 100 items and drops the oldest by time,
except the item that went to the clipboard as C, which is spared until a newer
convenience item goes there.

**Deleting.** Delete (a card's menu or the item screen; both ask first)
and *Me › Clear synced history* remove the item here, and are sent as a `delete`
to every connected peer on version 2 (an older peer keeps its copy; devices that
are away learn from the `Deleted` list of the next head). A `delete` from a peer
does the same here, and never touches the clipboard. Each removed item is
remembered by its signature (the latest 2000, in the App Group, so the Share
extension's node honours them too), and incoming entries and history batches skip
those - so nothing deleted comes back, even from an older peer that resends its
history.

**Device names.** Without Apple's user-assigned-device-name entitlement, iOS
16+ reports every device as plain "iPhone" or "iPad", so that is what peers
see until you set *Me › Device name*. The app reads the OS name on the main
actor and stores it, with that setting, in the App Group - the Share extension
and background rounds send the same name without touching UIKit.
Beacons are unauthenticated, so a name heard in one is only kept in memory and
shown for nearby devices (and for a paired one with no stored name yet). The
handshake's signature doesn't cover its name either, so a name from a handshake
is stored - for a paired, passcode-paired or just-accepted device alike - only
once that connection decrypts its first line (normally the peer's history
batch, a round trip later), which a replayed handshake never can: one key
covers both directions, so one of our own lines sent back ends the connection
instead of counting. A paired
device's rename shows once it reconnects. Every name a peer sends loses control,
bidi and zero-width characters (`DeviceName.sanitize`). Every id starts with
the same key header, so devices are told apart by a fingerprint, the first 4
bytes of the SHA-256 of the id ("AB12·CD34", the same on every platform;
"Device AB12·CD34" stands in for a missing name): a pairing request shows it
under the requester's name, to compare with *Me › Fingerprint* on that device.

**First launch.** A sheet with three steps comes up over the tabs: Welcome, Privacy
(what ClipLink does with your data, a link to https://cliplink.uaena.io/privacy.html,
and Agree or Disagree), then Permissions. Until Agree the app creates no identity,
starts no node, sends no beacon and reads no clipboard, and Background App Refresh
schedules nothing. Disagree goes back to Welcome: an iOS app may not quit itself.
Agree is kept as `privacy_agreed` (the same key as on Android and HarmonyOS);
installs from before the onboarding see the consent once too. On Agree the engine
starts, which is when iOS asks for Local Network, and whatever was already copied
stays unread. Permissions has two rows, each with its own Allow: *Send clipboard on
open* and *New item notifications* (the system prompt; the switch only turns on if
you allow it). *Send clipboard on open* is on by default, so its row usually shows Allowed already.
Notifications can be left off, and Me has the same switches. (The Share
extension does not check the consent.)

**Pairing requests.** A device that has never been trusted can ask to pair at
any time ClipLink is open. iOS has no Discoverability setting (the Off / When
pairing / On choice on Windows, Android and HarmonyOS); it behaves like *On* while
the app is open: the acceptor takes its handshake (nothing is trusted
yet) and raises a system alert over whatever is on screen - a tab, the pairing
sheet, the QR scanner, Quick Look - titled "Pair with {name}?", with one line
("Only trust it if you're pairing it now.") and its fingerprint
("Fingerprint: AB12·CD34", to compare with *Me › Fingerprint* there).
**Ignore** is the bold default and **Trust** the other button; there is no Deny,
because ignoring only holds that device back for two minutes (Block is how you
stop one). With ClipLink in the background, a request becomes a notification
with the same two actions (Trust needs the phone unlocked; the notification
carries the device's id and address, so Trust works after the connection is gone
and the device is dialled when it next can be). If notification permission hasn't
been asked yet (by the onboarding's *New item notifications* or the same switch in
Me), iOS asks for it the first time the pairing screen opens. Only the app takes requests:
the Share extension never does. Protections, since anyone on the Wi-Fi can
knock: a blocked device is refused before anything else, one request per device
at a time (the first connection wins, like the other platforms), at most 3
waiting, and at most 6 new requests per 10 minutes - past that they're dropped
without a prompt. A stranger's beacon is never a reason to dial it: a request
starts from a scanned code, a typed address, or *Trust* on a nearby device in
Devices (the beacon's fifth field is always `-` and ignored on receipt). Opening
the pairing screen, pairing by address or code and trusting a device all end any
quiet time held against ignored or removed devices
(`SyncEngine.liftRequestQuiet`).

**Blocking.** A device's ⋯ menu in Devices (and its detail screen) has *Block*: from then on its
connections, beacons and pairing requests - even with the right passcode or a
scanned code - are dropped before they register anything, it is never dialled,
and its card sits in a *Blocked* section in dark gray. Blocking also removes
trust. *Unblock* only lets it talk again; it is not trusted until paired anew.
The list is local to this iPhone (`blocked_devices.json` in the App Group).

**Toasts.** Only what the screen can't already show: an error, a paste that
needed permission, a copy that has no other feedback. Pasting, receiving,
sending, saving a setting and clearing something all show their result in the UI
itself and say nothing more.

**Card transparency** starts at 35%, the same default on every platform (*Me ›
Appearance* has the slider). Only a fresh install gets it: a value someone has
already chosen is kept.

**Files.** Hashes go out UPPERCASE: Windows' echo suppression compares
uppercase hex, and a lowercase hash makes it re-broadcast your file. Blobs are
stored lowercase-keyed; peers' own spellings are always echoed back
byte-for-byte. Incoming streams are locked to one sender and checked for chunk
order (the other ports interleave two senders into a corrupt file), and
missing blobs are re-requested on every connect. At most 8 streams come in at
once: a file whose stream went by for want of a slot (a share of many files)
is asked for again once that stream ends, and an unanswered request up to 3
more times, 15 s apart. Files go out to each peer 3 at a time, the rest in
turn. A file's name - a peer's, or one shared in - follows Windows'
`FileNames.Safe`, as on Android and HarmonyOS, so it reads the same on every
device (`FileStore.sanitize`): only its last path segment, without control,
bidi or zero-width characters, `\/:*?"<>|` as `_`, no trailing dots or
spaces (leading ones stay), and at most 120 UTF-16 units and 240 UTF-8 bytes,
cut by code point with its extension kept.

**The pairing QR code is a link** to the website, `https://cliplink.uaena.io/pair/#<pairing info>` (`Shared/Core/Protocol/PairingLink.swift`; the format is in `docs/protocol.md`), so the system camera or any scanner app that reads it opens ClipLink if it is installed and the website, with the downloads, if not. `PairingInfo.parse` takes the link or the bare JSON. `ClipLinkApp`'s `.onOpenURL` hands a pairing link to `AppModel.openPairingLink`, which shows the pairing sheet and starts pairing, as if the code had been scanned in the app. Opening it from the system needs **Universal Links**: the site's `/.well-known/apple-app-site-association` names the app (team ID and bundle ID), and the app needs the Associated Domains entitlement `applinks:cliplink.uaena.io`. That capability needs a paid Apple Developer Program team, so it is only in `ClipLink.Release.entitlements`, which the Release configuration uses; Debug keeps `ClipLink.entitlements` and so signs with a free personal team (links then open the website). To run a Release build on a personal team, point Release's `CODE_SIGN_ENTITLEMENTS` back at `ClipLink.entitlements`. Keep the two files' other keys the same.
