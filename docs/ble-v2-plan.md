# ClipLink BLE v2 plan: Windows advertises, phone dials, hot standby

Branch `feature/ble-fallback`. `W:` = `windows/ClipLink`, `H:` = `mobile/harmonyos/entry/src/main/ets`. This replaces the 20 s fallback clock in `docs/ble-fallback-design.md` rev 2 for the phone-to-PC pair. Line numbers were checked on this branch where given; recheck the rest before editing.

## 1. Summary

- **Who advertises.** The PC advertises over Bluetooth and the phone connects to it. Huawei phones won't put a third-party advert on air ("not huawei advertiser"), but they find a Windows advert within one scan window. The phone still has its own advertising code, but nothing relies on it.
- **Instant fallback.** While the ClipLink page is open on the phone and the PC is trusted and has BLE keys, the phone keeps a quiet Bluetooth link to the PC open next to Wi-Fi. Wi-Fi carries the traffic, and the Bluetooth link only sends a small ping every 3 s.
- **When Wi-Fi drops,** sending moves to that open link at once. Nothing has to connect, so there is no 20 s wait.
  - Short text and deletes are already sent on both links while the standby is up, so a clip copied as Wi-Fi dies still arrives, over Bluetooth.
  - Everything else is fetched through the normal history catch-up as soon as the switch happens.
- **When Wi-Fi comes back,** traffic moves back to it. The Bluetooth link stays open, so the next drop is just as fast.
- **No standby open** (PC just woke, or the link dropped): the phone scans with no delay and connects within about 2 s of seeing the PC.
- **Security does not change.** Both devices still prove who they are with Ident, then do the normal encrypted handshake.

## 2. Roles and discovery

| Pair | Peripheral (advertises, GATT server) | Central (scans, dials) |
|---|---|---|
| Windows to HarmonyOS | **Windows** (new) | **HarmonyOS** (existing `BleController.dial`) |
| Windows to Android | Windows (new); Android (existing, secondary) | Android (later); Windows (existing, secondary) |
| Phone to phone | unchanged, secondary | unchanged |

**Windows advert.**
- `GattServiceProvider` for service `81060000-…`:
  - Rx `81060002`: WriteWithoutResponse, Plain;
  - Tx `81060003`: Notify, Plain;
  - `StartAdvertising(IsConnectable=true, IsDiscoverable=true, ServiceData=token)`. Debug builds can try `IsDiscoverable=false` without a rebuild: `ClipLink.exe --advert-discoverable false`.
- The advert **carries the token** (ble-wire §4, from this PC's own key in use) as `ServiceData`. The PC advert is whatever Windows builds plus an AD `0x21` section with the ClipLink UUID and the token (ble-wire §2). Field result (Windows 11 26200, Intel AX200):
  - With no `ServiceData`, Windows lists every published GATT service's UUID (here `0x180A`, another app's 128-bit service and ClipLink's), which overflows 31 bytes: the status stays Aborted and nothing is on air.
  - With `ServiceData`, the status still reads Aborted (sometimes StartedWithoutAllAdvertisementData), but the advert is on air and connectable, with the `0x21` section. The ClipLink UUID may be missing from the UUID lists.
  - The PC uses a rotating private address.
- Scanners must not rely on the UUID list or a service-UUID scan filter, and read service data from the raw advert bytes (HarmonyOS mislabels 128-bit keys in `serviceDataMap`).
- The token changes with the salt (`AdvertSalt`: about every 10 minutes, never while a central is connected, and at each new start) or the key in use; a new token restarts the advert (`AdvertPlan`).
- It advertises while all of these hold:
  - Bluetooth switch on;
  - radio on;
  - `IsPeripheralRoleSupported`;
  - `BleKeys.KeyInUse != null`;
  - at least one trusted, unblocked peer with keys.
- The PC is on mains power, so it advertises whether or not anything is a candidate.
- Aborted and StartedWithoutAllAdvertisementData count as running. The advert starts again (next 1 s tick) when the status is Stopped or StoppedWithError, when the radio turns on, and when the PC resumes from sleep (`AdvertResets`). Since a lost advert also reads Aborted, one that reads Aborted with no central connected is restarted every 60 s (`AdvertPlan.Recheck`). Only a `StartAdvertising` or provider creation that throws is a failure; 3 throwing starts in a row make the provider again.
- Never read the PC's own advert address.

**Phone discovery.**
- `BleAddressBook` (new, persisted in Preferences, 24 h TTL, 16 entries) maps `address -> deviceId`. An entry is written only after Ident succeeds.
- A tokenless sighting is handled by what the book says about its address:

  | Address | Owner is a candidate? | Action |
  |---|---|---|
  | known | yes | dial now with `expected = owner`; no `TokenlessBudget` use |
  | known | no (already has a BLE link, or backed off) | ignore |
  | unknown | - | dial within `TokenlessBudget` (existing, 1 per 10 s); Ident says who it is |

- The pre-dial `quietAddress` (H:ble/BleController.ets:193) goes. An address is quieted only when Ident fails (existing, 2 min), so a dropped standby can redial at once.
- If the PC rotates its address, the book only misses, and the tokenless path still works.

## 3. Hot standby state machine

### 3.1 Slots
- Per peer, each side has at most two links:
  - the **map entry** (`connectionsByDeviceId` / `SyncManager.connections`): the only link that sends normal traffic;
  - the **standby slot**: the existing drain slot, W `drainingBle` (W:Engine/ClipLinkEngine.Draining.cs:15), H `LinkDrain`, holding at most one BLE link.
- Both links run their read loops and message handlers, so either can receive.
- **One BLE link per peer**, across both slots. A newer proven BLE link replaces the older one: the existing Defer then TakeOver.

### 3.2 Standby wanted (phone, per trusted peer P)
`BleGate.mayRun` (switch on, permission, page visible) ∧ P trusted and unblocked ∧ `ring.hasBothKeys(P)` ∧ P not in `BleBackoff`.

IP state is not a condition, and the quiet clock leaves the central rule. P is a **candidate** when standby is wanted and P has no BLE link in either slot.

### 3.3 States

```
NONE ──IP proven──────────────────▶ IP
NONE ──BLE proven─────────────────▶ BLE          (map entry, carries traffic)
IP   ──BLE proven, peer has cap───▶ IP+SB        (BLE parked: no head, no file asks, no ble_key, no SyncLink)
IP+SB──IP closes (any reason)─────▶ BLE          (promote: open SyncLink, history_head over BLE, send ip_lost)
BLE  ──IP proven──────────────────▶ IP+SB        (existing Defer→TakeOver; BLE parked, not drained)
IP+SB──BLE drops──────────────────▶ IP           (phone: candidate again, redial at once)
BLE  ──BLE drops──────────────────▶ NONE         (phone: scan urgent, dial on first sighting)
any  ──page hidden / BT off / radio off──▶ BLE links closed (both slots)
any  ──unpair / block─────────────▶ all links closed (both slots, both platforms)
```

Peers without the `ble-standby` cap (old builds) keep today's behaviour: `Refuse` while IP is up, and a 30 s / 60 s drain after IP takes over.

### 3.4 Switch to BLE: what closes the IP link
Every trigger closes the IP map entry. Its existing teardown then promotes the standby (W `PromoteDrained` via Peers.cs:1337, H `promoteDraining`). The side that closes sends `ip_lost{tag}` over BLE (§4), so the other side switches within one BLE round trip.

| # | Trigger | Where | Time to switch |
|---|---|---|---|
| 1 | **Local address gone.** Phone `netLost`/`netUnavailable`: close the IP links whose local address belonged to that network. If the local address can't be read, close all LAN IP links. Off-LAN links stay. PC `NetworkChange.NetworkAddressChanged`: close each IP link whose local address is no longer on any up interface. | new `NetWatch` on both sides | about 0 ms |
| 2 | `ip_lost{tag}` received for an IP link to that sender with this tag | both | one BLE round trip (about 50-150 ms) |
| 3 | **IP silent, BLE alive.** IP link silent ≥ 6500 ms (2 pings + 0.5 s) and the standby heard something < 6500 ms ago | 1 s standby tick, both | 6.5-7.5 s; text is not delayed (dual-send) |
| 4 | TCP error, or the heartbeat watchdog (W 15 s, H 9 s) | existing | backstop |

Supporting changes:
- Windows `HeartbeatIntervalMs` 5000 -> 3000 (W:Engine/Networking/PeerConnection.cs:25). HarmonyOS is already 3000. Watchdogs are unchanged.
- **Dual-send.** While P has a standby and named the cap, every live `entry` whose encrypted line is ≤ 4 KiB, and every `delete`, also goes on the standby's live lane.
  - This is the only part that makes PC-side Wi-Fi loss and silent IP death instant for text.
  - 4 KiB keeps BLE airtime small next to A2DP.
- **Sender order rule (receiver).** A live entry from P is applied to the clipboard only if its `Timestamp` ≥ the newest `Timestamp` this run has applied from **P**. Otherwise it goes into history only.
  - Comparing within one sender's clock avoids cross-device clock skew.
  - It covers a big IP-only item that lands after a newer dual-sent one.
  - It reuses W `QueueReceived(…, unlessChangedSince)` and H `stale ? 'held'`.

### 3.5 Resend on promotion
- There are no per-item acks, and none are added.
- On promotion, the promoted link sends `history_head`: W `SendHistory(conn, promoted: true)`; H opens the SyncLink, then `sync.announce(link, true)`. The peer asks for what it lacks under `LinkPolicy` (text, and pictures under the cap).
- That head is a delta when the last head sent to the peer settled (its link stayed open 24 s after it): only the tombstones recorded since it (`DeletedEntries` mark, W/H `HeadMarks`) and the newest 20 keys, about 3 KB in place of about 85 KB. It goes on the history lane, so a clip copied just after the switch is not stuck behind it (ble-wire.md §10.4).
- Files keep the existing `AbandonTransfersFrom`/`retryFile` path and come back over IP.
- Duplicates are harmless: `addToHistory` returns false for a known key on both sides.

### 3.6 Switch back to IP
Unchanged. The new IP link is deferred until proven (`LinkPrecedence.Decide` Defer), then `TakeOver` -> `Retire` puts BLE in the standby slot. For cap peers it is **kept**: no `DrainRule` timer. The head goes over IP as today.

### 3.7 Flapping
- The BLE link never closes on IP events. Each IP loss costs one `history_head` (a few KB) over BLE.
- `ip_lost` names one IP session by tag. A late `ip_lost` can't kill the newer IP link.
- The device-row transport icon shows IP only after the IP link has been proven for 3 s. This delays an icon, never data.
- No hold-down timer is added. Add one only if field step 6 shows more than 1 switch per 10 s; BLE carries traffic meanwhile, so it stays invisible.

### 3.8 On-demand connect (no standby)
- No quiet timer. `BleScanDuty.urgent()` resets to continuous low-latency scanning when the phone loses IP with no standby, and on every BLE drop.
- On sighting, dial at once. `CONNECT_TIMEOUT_MS` 10000 -> 6000 (H:ble/BleGattClient.ets:110), with one immediate retry.
- Ident takes 5 s per step. The handshake is existing: 10 s on the phone, 15 s on the PC.
- Field result: about 2 s from scan start to Tx subscribed.
- No direct connect in parallel with the scan: `dial` stops the scan (BleController.ets:217-224), and that redesign is not worth it now.

### 3.9 Timers

| What | Value |
|---|---|
| Heartbeat ping, all links | 3 s on both |
| Watchdog | W 15 s, H 9 s (unchanged) |
| IP silence with live BLE | 6.5 s, checked every 1 s |
| Standby slot, cap peer | no timer |
| Drain, non-cap peer | 30 s settled / 60 s hard (unchanged) |
| Phone GATT connect | 6 s, one retry |
| Ident | 5 s per step on the central; 5 s total on the Windows peripheral |
| Failed-Ident address quiet | 2 min (unchanged) |
| Tokenless budget | unchanged; known addresses bypass it |
| Address book | 24 h, 16 entries, persisted |
| Dual-send threshold | encrypted line ≤ 4 KiB; deletes always |
| Transport icon debounce | IP shown after 3 s proven |
| Advert restart | next 1 s tick, on radio On, on resume, every 60 s while Aborted with no central |

## 4. Wire changes (docs/ble-wire.md new §10, vectors)

Advert bytes, Ident, segments, UUIDs and the stream start are **byte-identical**. Ident is defined by role (central writes C1, peripheral sends P1), so the flip changes no bytes. Ident still authenticates both sides, and the handshake still checks `PeerDeviceId == Ident peer`, `WasAlreadyTrusted` and `!NewlyTrustedViaPassphrase`, with `acceptsStrangers: () => false`.

1. **Cap `ble-standby`** in the handshake `Caps` list.
   - W: `StandbyCap` in `CurrentCaps` (W:Engine/Networking/HandshakeMessage.cs:64).
   - H: `BLE_STANDBY_CAP` in `PeerCaps.ets` (next to :22), plus the own caps.
   - Meaning: "I park a BLE link beside IP, accept dual-sent lines, send and obey `ip_lost`, and ping every 3 s".
2. **Session tag** of a link: `tag = lowercase hex(SHA-256("CLB1-tag" ‖ sessionKey)[0..8])`.
   - `"CLB1-tag"` is the ASCII bytes `434c42312d746167`.
   - `sessionKey` is the 32-byte key the handshake already derives (W:Engine/Networking/PeerConnection.cs:337 into :181-182; H `sha256(sharedSecret)`).
   - Vector: key `000102…1f` -> `0c69c61453a96765`.
3. **Line `ip_lost`**, sealed on the BLE session like any line:
   `{"Type":"ip_lost","Payload":"{\"Session\":\"0c69c61453a96765\"}"}`
   - Sent over BLE only, to cap peers. Accepted on any link.
   - Receiver: if its IP link to that sender (map entry or standby-era IP) has this tag, close it. An unknown tag is ignored.
   - Sent once by the side that closed an IP link to a cap peer, for any reason except:
     - a CLOSE or unpair from that peer;
     - a takeover by a newer IP link;
     - our own stop.
   - Replay is harmless: lines are sealed per session, and a tag names one past IP session.
4. **Standby rules (behaviour).**
   - A parked link carries only pings, dual-sent `entry`/`delete` lines, and `ip_lost`.
   - It gets no `history_head`, `history_request`, file asks or `ble_key` until promotion.
   - Promotion sends `history_head`.
5. **§2 note.**
   - A Windows peripheral advert is the platform's packet plus a `0x21` section with the ClipLink UUID and the PC's token; the ClipLink UUID may be missing from the UUID lists.
   - Scanners accept any flags, find the PC by its service data, and read it from the raw bytes.
6. **§6 V table row.**
   - Windows peripheral Tx: `GattSubscribedClient.MaxNotificationSize`, re-read before each notify.
   - Rx packet size is the central's.
7. **§7.** Windows may be the peripheral. The stream opens on the central's Tx subscription (§7.4), the same as the HarmonyOS server.

Vectors (`docs/tools/ble_vectors.py` -> `docs/ble-vectors.json`), a new block:
```json
"standby": {
  "cap": "ble-standby",
  "session_key": "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
  "tag_prefix": "434c42312d746167",
  "tag": "0c69c61453a96765",
  "ip_lost_line": "{\"Type\":\"ip_lost\",\"Payload\":\"{\\\"Session\\\":\\\"0c69c61453a96765\\\"}\"}"
}
```

## 5. Windows work (W:)

| File | Change |
|---|---|
| `Engine/Ble/IBlePeripheral.cs` **new** | `event Action<IBleServerLink> CentralSubscribed; void Advertise(bool on); bool Supported`. `IBleServerLink : IBlePacketLink`. |
| `Engine/Ble/PeripheralIdent.cs` **new** | Body moved from `EngineTests/BleFakes.cs` `Phone.IdentAsync` (:97): read C1 -> P1 signed with `KeyInUse` -> read C2 -> `BleIdent.MatchC2` over `TrustedPeerKeys` (current + previous, unblocked) -> P2. 5 s total deadline. `Func<byte[]> nonce` for the vector test. On failure, send CLOSE reason 4 and ignore the session from then on (Windows has no kick). |
| `Engine/ClipLinkEngine.BlePeripheral.cs` **new partial** | `AdvertiseTick` from `BleTick`. `OnCentral`: `BleStream` -> `PeripheralIdent` -> `HandshakeBle(stream, peer)` (W:Engine/ClipLinkEngine.Ble.cs:283, unchanged) -> `HandleNewConnection`. |
| `Engine/ClipLinkEngine.Standby.cs` **new partial** | `Park(conn)`, `IsParked`, `StandbyTick` (silence rule), `SendIpLost`, `HandleIpLost(tag)`, `DualSend(peer, line)`. |
| `Engine/ClipLinkEngine.Draining.cs` | `PromoteDrained` (:63): replace `draining.Ip != ip` (:66) with `if (OverBle(ip)) return false`, which fixes the IP-replaced-by-IP miss. After `TryAdd`, `SendHistory(draining.Ble)` and `SendIpLost` if this side detected the loss. `DrainTick`: skip `ShouldClose` for cap peers. |
| `Engine/Networking/LinkPrecedence.cs` | `Precedence.Standby`: `Decide(Ble, Tcp)` returns Standby when the BLE conn has the cap, else Refuse. `Drains(Tcp replaces Ble)` keeps cap peers with no timer. |
| `Engine/Networking/StandbySignals.cs` **new, pure** | `IpLooksDead(ipSilent, bleSilent)` (6.5 s); `DualSendable(type, lineBytes)` (≤ 4096 or delete); `SessionTag(key)`. |
| `Engine/Networking/SenderOrder.cs` **new, pure** | Newest applied `Timestamp` per sender; `ShouldApply(peer, ts)`. |
| `Engine/Networking/PeerConnection.cs` | `HeartbeatIntervalMs` 3000 (:25); `SilentFor`; `SessionTag`; `LocalAddress` for TCP links. |
| `Engine/Networking/HandshakeMessage.cs` | `StandbyCap`. |
| `Engine/ClipLinkEngine.Peers.cs` `RegisterConnection` | On Standby: `Park` instead of `Close`. Skip `SendHistory`/`RequestMissingFiles` (:1296-1297) and `BleKeysProven` (:1317) when parked. Never `Retire` a parked conn. `ip_lost` handling. `SenderOrder` at the live-entry apply point. |
| entry broadcast and `BroadcastDelete` | Also `DualSend` to the standby. |
| `Engine/ClipLinkEngine.Ble.cs` | `BleLoop` runs when the central **or** the peripheral is set. Extract `TrustedPeerKeys(first)` from `IdentBle` (:265-277). The central keeps its 20 s clock and skips peers with any BLE link. Separate BLE dial reservation from IP reservation (`TryReserveBleDial`). |
| `Engine/ClipLinkEngine.Api.cs` `UntrustDevice` (:203) and block | Also take and close the standby slot. |
| `Engine/ClipLinkEngine.BleSwitch.cs` | The off switch also stops advertising; on starts it again. |
| `Engine/NetWatch.cs` **new** | `NetworkAddressChanged` -> local-address-gone rule -> close + `ip_lost`. |
| `Bluetooth/WinGattServer.cs` **new** | `IBlePeripheral`, as in the field `Serve.cs`. Per-`GattSession` link map. Advert restarts (§2). |
| `Bluetooth/WinServerLink.cs` **new** | Per session. The stream opens on `SubscribedClientsChanged`. `WriteRequested`: take the deferral, `GetRequestAsync`, feed in arrival order. Out-of-order completion is covered by segment seq + `ReorderBuffer`; test it. Notify per client, awaited, never broadcast. `ValueMax` = `MaxNotificationSize`, re-read each packet. Log `MaxPduSizeChanged`. `Dropped` on session Closed or unsubscribe. |
| `Engine/EngineModels.cs`, `AppOptions.cs` | `BlePeripheral` option; `WinGattServer` unless `LoopbackOnly`. |
| `ClipLinkEngine.BleTrace.cs` | Trace lines: `standby parked`, `promoted`, `ip_lost sent/recv`, `mtu=`. |
| `BluetoothPage.xaml(.cs)` | Peripheral-unsupported icon state, with no text. |

## 6. HarmonyOS work (H:)

| File | Change |
|---|---|
| `ble/BleController.ets` | Central candidate (:170-171): drop `fallback.isQuiet(id)`, use `!host.hasBleLink(id)` in place of `!host.hasLink(id)`. `sighted` (:182-204): use `BleAddressBook`; remove the pre-dial `quietAddress` (:193). The key-order rule (:202) applies to token matches only, and only while this phone's own advert is on air (both sides can dial); otherwise a token match (the PC's advert) is dialled at once. `dial`: the drop check uses `hasBleLink`. `handOver` ok -> `book.learn`. `duty.urgent()` on IP loss with no standby and on BLE drop. The advert path keeps `isQuiet` (secondary). |
| `ble/BleAddressBook.ets` **new, pure + store** | `learn`, `owner`, `forget(deviceId)` on unpair; 24 h TTL, 16 entries, Preferences. |
| `ble/BleHost.ets`, `ble/BleAppWiring.ets` (:36-41) | `hasBleLink`; `reserveBle`/`releaseBle` on a new `bleDialing` set, separate from `connectingTo`. |
| `ble/BleGattClient.ets` | `CONNECT_TIMEOUT_MS` 6000 (:110). `askMtu` (:222-228): log the result and any error code (today it is swallowed), retry once on 2900011, keep `BLEMtuChange` updating V. Before vs after discovery is a field test. |
| `networking/BleScanDuty.ets` | `urgent()`: `since = now`. |
| `networking/LinkDrain.ets` | Becomes the standby slot: `keep(id)` (cap ∧ controller running) skips the timer; a `watch` hook for the silence rule. `takeBack`, `forget` and `closeAll` stay. |
| `networking/StandbySignals.ets` **new, pure** | The same constants and functions as Windows: `ipLooksDead`, `dualSendable`, `sessionTag` (uses `ble/Sha256.ets`). |
| `networking/SenderOrder.ets` **new, pure** | The same as Windows. |
| `networking/PeerCaps.ets` | `BLE_STANDBY_CAP`. |
| `networking/PeerConnection.ets` | `silentMs`, `sessionTag`, `localAddress`. |
| `networking/SyncManager.ets` | `registerConnection` (:621-627): with a cap peer and a live IP link, **park**: `draining.drain`, handlers, `listen`. **No `sync.open`** (HistorySync fans `delete` and `askForMissing` out to every open SyncLink, HistorySync.ets:287, :759). No `announce`, no `requestMissingFiles`, no `bleKeys.sessionProven`. Live `entry`/`delete` handling must work without a SyncLink. `promoteDraining` (:732): `sync.open` + `announce`, `ip_lost` if this side detected the loss, `peerLinkCallback(id, true, true)`. `broadcastEntry` and delete: dual-send. `ip_lost` handling. `SenderOrder` in `handleLiveEntry`. New `hasBleLink`, `closeIpLinksOn(net)`. Unpair and block already close the slot (:748, :762). |
| `networking/NetWatch.ets` **new** | `connection.createNetConnection().register()`. `netLost`/`netUnavailable` -> `closeIpLinksOn(netHandle)`. `netAvailable` -> run the reconnect pass now. |
| `pages/Index.ets` | Wiring only: start and stop `NetWatch` with the page lifecycle. |

## 7. What stays as a secondary path
- HarmonyOS advertiser and GATT server (`BleRadio.advertise`, `BleGattServer`): unchanged, on the old quiet-clock rule. Used where a phone's advert does get on air.
- The Windows central (`WinBleCentral`, `BleLoop`, `BleFallbackClock`): unchanged, for phones that advertise (Android later, other HarmonyOS builds). It skips peers that already have a BLE link.
- `BleFallback.ets` is kept only for the advert path and `traceMatch`. Delete it in a later cleanup.
- Peers without the cap get today's Refuse plus the 30/60 s drain.

## 8. Tests

**Unit, both platforms:**
- session tag and `ip_lost` line against the vectors;
- `StandbySignals` boundaries (6.5 s; 4096/4097 bytes; delete always);
- `SenderOrder` (an older timestamp from the same sender goes to history only; another sender is unaffected);
- `LinkPrecedence` Standby/Refuse by cap; `Drains` with no timer for cap peers;
- Windows `PeripheralIdent`: with Np pinned, `central_stream_bytes` gives `peripheral_stream_bytes`; a stranger C2 gives no link plus CLOSE 4; no P1 before subscribed; the 5 s deadline;
- HarmonyOS `BleAddressBook` (TTL, cap, forget, persisted);
- `LinkDrain` keep/watch;
- `BleController` candidate rule with a fake host:
  - IP but no BLE link -> candidate;
  - a standby link -> not a candidate;
  - a known address of a linked peer -> not dialled;
  - an unknown address -> within budget;
  - a failed Ident -> the address is quieted;
  - a BLE reservation does not block an IP dial.

**Engine tests (W:ClipLink.EngineTests):** `FakePeripheral` and a `PhoneCentral` fake (`CentralIdent.RunAsync` + `PeerConnection.CreateAsync` over `MemoryPacketLink.Pair()`) plus loopback TCP.
1. No IP: the BLE link goes into the map at once.
2. IP up: BLE is parked; the fake gets only pings and dual-sent lines, never a `history_head` or `ble_key`.
3. The IP link closes: promotion, then `history_head` and `ip_lost` over BLE.
4. `ip_lost` with the current tag closes IP; a stale tag is ignored.
5. IP silent 6.5 s with BLE pinging: IP closes. Both silent: IP is kept until the watchdog.
6. A dual-sent entry is applied once; an older entry from the same sender goes to history only.
7. IP back: BLE is parked again and is still open after 60 s. A non-cap peer still drains (regression).
8. IP replaced by IP, then closed: BLE is promoted (the :66 fix).
9. Untrust or block closes the standby.
10. The Bluetooth switch off stops the advert and closes the standby.
11. The advert runs only with `KeyInUse` and a keyed peer.
12. `WriteRequested` completions out of order are reassembled.
13. The existing `BleFallbackEngineTests` still pass.

## 9. Field test script
JENNIE + SGT-AL10, BT headphones on A2DP throughout, ClipLink page visible, hdc hilog + PC console with timestamps.
1. **Advert probe.** WWR-only Rx accepted? With `--advert-discoverable false` (debug), is the `0x21` service data still on air? Does the token in it match the PC's key, and change at a restart? Does the advert continue while a central is connected?
2. Wi-Fi on, page shown: `standby parked` on both sides within 3 s; `mtu=` logged on both (expect ≥ 185); the device row shows IP.
3. Copy on the PC: goes over TCP, plus the dual-send line on BLE.
4. **Phone Wi-Fi off.** `netLost` -> promoted in under 200 ms; the PC logs `ip_lost recv`. A copy within 100 ms of Wi-Fi off arrives in under 1 s, both ways. **Pass: the first copy after Wi-Fi off arrives in under 1 s.**
5. **PC Wi-Fi off / cable pulled:** the same as 4, from the PC side.
6. **Silent loss** (firewall blocks the ClipLink port): short text arrives at once via dual-send; the switch within 7.5 s; a big text copied in that window arrives after promotion.
7. Wi-Fi back: IP is active again, the same BLE session stays parked (no reconnect line). Toggle Wi-Fi 5 times in 30 s: no lost or duplicate cards, one BLE session, count of switches logged.
8. Page hidden: the standby closes on both sides. Shown again: standby within about 2 s.
9. Phone BT off and on with Wi-Fi off: an on-demand link within 5 s of radio on.
10. PC sleep and resume: the advert comes back; the phone relinks within 3 s of the first sighting.
11. A second, untrusted ClipLink PC nearby: one Ident try, the address rests 2 min, the trusted PC still links.
12. 30 min idle standby: no audio stutter; phone battery against a baseline.

## 10. Risks and open questions
- **MTU.** The cause of the field "23" is unknown: maybe Windows read `MaxPduSize` before the exchange, maybe `setBLEMtu` failed silently. Log first; test requesting before discovery only if V stays at 20. At V=20, text and pings still work and `LinkRate` shrinks the picture cap.
- **Rx WWR-only.** If Windows or HarmonyOS refuses it, add `Write` and `Respond()` on the server.
- **`IsDiscoverable`** puts the PC name in the scan response. The default is `true` (field-proven). Adopt `false` only if step 1 shows the service data stays on air; otherwise accept the name and note it in the privacy section. The PC address rotates.
- **A real abort reads like a working advert.** Aborted counts as running, so an advert the radio lost can't be told from one on air. Radio on and resume restart it, and an Aborted advert with no central restarts every 60 s, so a loss with no event behind it lasts at most a minute. Check in field step 10.
- **Windows can't kick a central.** A stranger holds a session until it leaves. Accepted.
- **Local address on HarmonyOS.** Whether the TCP socket's local address can be read and tied to a `netHandle` needs checking. The fallback is to close all LAN IP links on `netLost` (BLE carries traffic, and IP reconnects).
- **Standby cost.** A2DP coexistence and battery are field step 12. If it costs too much, request a low-power connection interval on standby and high power on promotion (`updateConnectionParam`), later.
- **Single-role controllers** may stop advertising while a central is connected, which blocks a second phone (step 1).
- **Foreground only.** HarmonyOS BLE runs only with the page visible (BleGate), so there is no standby in the background. Unchanged, by request.
- **Data without a SyncLink.** HarmonyOS live `entry`/`delete` handling on a parked link must not need a SyncLink. Check it when implementing.
