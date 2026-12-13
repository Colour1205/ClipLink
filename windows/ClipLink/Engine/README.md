# windows/ClipLink/Engine/ — the ClipLink engine

The whole P2P node, compiled into the ClipLink app (`windows/ClipLink`):
LAN discovery, peer connections, the clipboard watcher, history, trust and
pairing. It's plain C# with no UI in it. The app runs it in-process; the
namespaces keep the `ClipboardDaemon.*` names from when this was a separate
daemon process, so the iOS interop harness and old notes still line up.

- `ClipLinkEngine*.cs` — the node. `Start(label, port, options)` loads the stores
  from `%APPDATA%\ClipboardDaemon` (files suffixed with the label; the app uses
  `"default"`) and starts everything (`EngineOptions`: the discovery port, whether
  to watch the clipboard, loopback only); `Stop()` ends it. Typed methods for the
  UI (`ClipLinkEngine.Api.cs` — including `ShareFilesAsync`, File Explorer's
  "Share to ClipLink": files sent like copied ones, without the clipboard)
  and events (`HistoryChanged`, `DevicesChanged`, `PairingRequested`,
  `PairingResolved`, `StatusChanged`, `TransfersChanged`, when a file starts
  arriving, is stored, fails or breaks off; progress is read by polling
  `GetTransfers()`, a list of `IncomingTransfer`), raised in order on a background
  thread — a UI marshals them to its own thread.
- `Discoverability.cs`, `ClipLinkEngine.Discoverability.cs`: who can find this PC
  and ask to pair: On, When pairing (only while the app's pairing view is open,
  `SetPairingScreenOpen`) or Off. Hidden means no broadcast beacon, beacons
  answered and sent only to trusted devices, and a stranger's handshake refused
  before its signature is checked; paired devices always reconnect, and pairing by
  address or a shared passcode is never gated. `DiscoverabilityRule` is the one
  rule every gate reads, the same on Android and HarmonyOS. Stored in
  `Identity/DiscoverabilityStore.cs` (`discoverability<label>.txt`, missing means On).
- `EngineModels.cs` — what the API hands out (`DeviceListing`,
  `HistoryItem`, `PendingPairing`, `PairOutcome`, `EngineStatus`, ...).
- `DeviceLabel.cs` — how to show a device's name safely, and its
  fingerprint (`Device XXXX·XXXX`, the same on every platform).
- `ConsoleLog.cs` — sends the engine's Console logging to a rolling
  log file (`%LOCALAPPDATA%\ClipLink\logs\cliplink.log`).
- `Clipboard/`, `Identity/`, `Networking/`, `Storage/`, `Crypto/` — the pieces
  the engine wires together (see `docs/protocol.md` for the wire format).
  `Storage/HistoryBatch.cs` is a peer's `history_batch` as one unit: all its
  new entries go into history in one step (one write, one `HistoryChanged`),
  and a batch that adds two or more gives them a shared `HistoryItem.BatchId`
  (in memory only), which the app shows as one stack on the Synced page.
  `Storage/HistoryHead.cs` and `Storage/BatchGroups.cs` are the `history_head`
  that goes first when a batch has two or more entries: the newest entry and
  the keys of the whole batch in one small message, so the receiver adds that
  entry and shows the stack (with its real size) while the big batch is still
  arriving; the batch then joins the same group.
  That is protocol 1. Protocol 2 (`Protocol: 2` in the handshake, both sides)
  sends no history on connect: each side sends a `history_head` of the keys and
  times of its history and its latest 500 deleted keys (`HistoryHead.SyncHead`),
  deletes what the other deleted, and asks (`history_request`, kept in
  `Storage/SyncRequests.cs`) for the entries it lacks - the newest alone first,
  the only one that goes on the clipboard (the "convenience item"), then the
  rest - each answered with one `history_batch`, in order. A delete on one device
  is sent to the others as a `delete` message (`ClipLinkEngine.BroadcastDelete`).
  An older peer keeps getting the head and the whole batch, and never a request
  or a delete. A version 2 peer whose handshake `Caps` lack `history-100` keeps
  25 items: its heads list at most 25 keys, none at or before its floor (the
  newest time among the entries it deleted here, kept per peer by
  `Storage/HistoryFloors.cs`). A peer whose `Caps` lack `big-files` is never
  offered a file over 1 GiB (no live entry, head, answer or stream). Both rules
  are `Storage/PeerSync.cs`, wired in `ClipLinkEngine.Compat.cs`. So is what a
  link carries (`Networking/LinkPolicy.cs`): a BLE link takes text, pictures up
  to a cap from its measured rate (`Networking/LinkRate.cs`) and no files, and
  writes through a two-lane outbox (`Networking/LinkOutbox.cs`). The BLE wire
  pieces (UUIDs, advert token, Ident, segments) are in `Ble/`, checked against
  `docs/ble-vectors.json`. The BLE keys are swapped over proven sessions with
  peers that name the `ble` cap (`ClipLinkEngine.BleKeys.cs`), kept by
  `Identity/BleKeyStore.cs` (DPAPI) under the rules of `Identity/BleKeyRing.cs`.
  The fallback itself, central only on Windows, is
  `ClipLinkEngine.Ble.cs`: a trusted device with BLE keys and no link for 20 s
  is scanned for, dialled through the platform's `IBleCentral` (the app's
  `Bluetooth/WinBleCentral.cs`), identified (`Ble/CentralIdent.cs`) and handed
  to `PeerConnection` as a byte stream (`Ble/BleStream.cs` behind
  `Networking/ILinkTransport.cs`), so the handshake and lines are unchanged.
  A device on BLE is still dialled over IP, and an IP link replaces the BLE
  one (`Networking/LinkPrecedence.cs`), which drains
  and comes back if IP goes (`ClipLinkEngine.Draining.cs`). The user's switch
  (`ClipLinkEngine.BleSwitch.cs`, the app's Settings > Bluetooth) turns it all
  off and closes the BLE links. What just arrived is listed on top, whatever its time, with the
  convenience item first and kept by the trim (`BatchGroups.Order`) - but only
  a sync whose newest item is newer than everything this PC already has puts
  anything on the clipboard or on top; an older one is stored quietly, by time.
  `Storage/ContentPrint.cs` and `Storage/LastWrite.cs` recognise content
  whoever copied it (see `design/sync-dedupe-spec.md`): a copy of what ClipLink
  just wrote, or of the newest item, is not sent again; a received item the
  clipboard already holds is listed but not applied; and the Synced page shows
  one card per content (`HistoryAccess.GetHistoryWithBatches`), deleting all of
  its entries. Nothing on the wire changes.
  `Storage/LocalFiles.cs` is the per-file check and payload (name, size,
  streamed SHA-256, no size cap) shared by copied files and shared ones, and
  their copy into the FileStore, which refuses a file changed since it was
  hashed.
  Several items sent by one action carry an optional, unsigned `Batch` tag
  (`Storage/BatchTag.cs`; a multi-file copy here tags its entries too). Live
  members are gathered (`Storage/ReceivedBatches.cs`,
  `ClipLinkEngine.Batches.cs`) and put on the clipboard in one write once all
  of them and their bytes are here (`Clipboard/GroupWrite.cs`: one file list,
  texts joined); anything newer on the clipboard meanwhile - a copy made
  here, or another item ClipLink applied (`Storage/ClipboardMark.cs`) -
  keeps them in history only.
  `Clipboard/ClipboardSync.cs` watches the clipboard through Win32 directly
  (`Clipboard/Win32Clipboard.cs`: a message-only window told of every change,
  no timer, no WinForms); anything slow - hashing copied files, preparing a
  received file or picture - runs off its thread, and the engine publishes
  local copies one at a time from a queue of its own.
  `Storage/SafeFile.cs` writes every store file (history, trust, deleted,
  blocked, settings) to a `.tmp`, then swaps it in keeping a `.bak`; reading
  falls back on the `.bak`. History is written in the background
  (`HistoryAccess.Flush` on stop). `Networking/Wire.cs` is the JSON written to
  the wire and the history file: fewer escapes than the default encoder, the
  same values for every reader, and an envelope built as UTF-8 without the
  nested strings.

Build: `dotnet build windows\ClipLink.slnx` — the engine is part of the app
project. Tests: `dotnet test windows\ClipLink.Tests` (the plain parts, linked in) and
`dotnet test windows\ClipLink.EngineTests` (not in the solution; the real engine on loopback, against a scripted peer and
against another engine; its files are named `zz-e2e-...` and deleted afterwards).
The iOS interop tests compile these same sources for macOS
(`mobile/ios/ClipLink/CoreTests/DaemonHarness`), patching a few lines by exact
text — `prepare.py` stops with "shim anchor not found" if one of those lines
changes.
