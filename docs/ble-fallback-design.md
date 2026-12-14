# ClipLink BLE fallback: design (rev 2)

Status: design only. Nothing has been built or tested. Items marked **TEST** need a check on real hardware: JENNIE (Windows 11 26200), the Android tablet and SGT-AL10. Nothing on iOS can be built or tested yet, because there is no Mac. Date: 2026-12-12.

## 0. Summary

- BLE is a third transport beside LAN TCP and Tailscale. It carries the same bytes as TCP: the plaintext handshake line, then the AES-GCM lines. The handshake, ECDSA auth, session cipher, heartbeat and sync logic stay as they are. Each app adds one more implementation of the byte-stream seam it already has.
- The link is GATT only: write-without-response going up, notify coming down. Windows has no LE L2CAP CoC for apps, so GATT is the one link that works for every pair.
- v1 roles:
  - Windows is **central only**.
  - Android and HarmonyOS are both peripheral and central.
  - iOS is **foreground only**, in both roles.
  - The Windows peripheral role, iOS background operation and L2CAP CoC are deferred to phase 2.
- The primary advert carries only the flags and the fixed ClipLink 128-bit service UUID. The scan response carries a 6-byte salted token as 128-bit service data under the same UUID. No company id is needed.
- After connecting, an Ident exchange runs as the first bytes of the stream. It tells each side who the other is without putting a stable id on air.
- Text always goes over BLE. Images go up to a per-link cap set from measured throughput, starting at 1 MiB raw. Files stay off BLE and arrive through the normal v2 history sync once IP comes back.
- No characteristic needs encryption or authentication, so no OS pairing ever happens. ClipLink's own crypto protects the data.

## 1. When the fallback starts and stops

### Candidates
A trusted peer becomes a BLE candidate when all of these hold:
- BLE fallback is on. It defaults to on once Bluetooth permission is granted.
- The peer is trusted, not blocked, and both sides hold each other's BLE key (§3).
- The peer has no entry in the connection map (`connectionsByDeviceId`, `SyncManager`, `links`), and has had none for 20 s. The clock starts at engine start or at the last disconnect.
- The peer is not in BLE backoff.

The IP reconnect loops keep running every 30 s as they do now. Each app has a fast trigger that starts the 20 s clock at once:
- Windows: the catch blocks around `ConnectToPeer` in `OffLanReconnectLoop` and `OnPeerDiscovered`.
- Android: `reconnectOffLanPeers` when every candidate address fails.
- HarmonyOS: `connectToAddress` returns `unreachable` or `silent`.
- iOS: `dial()` runs out of `remaining`.

### Radio duty
**Advertising** (Android, HarmonyOS, and iOS in the foreground) runs when at least one candidate exists and either of these holds:
- the app is in the foreground, or
- that candidate had IP or BLE contact in the last 24 h.

The foreground exception covers a PC that comes back after days to an isolated network: the user opens the phone app and the advert starts. Advertising stops when no candidate is left.

**Scanning** (all platforms) is filtered on the service UUID and runs only while a candidate exists:
- For the first 30 min after a candidate appears, the scan runs continuously.
- After that, it runs in duty-cycled windows of 10 s per minute until a hit. This saves battery and eases Wi-Fi/BLE coexistence on combo chips.
- Android must stay under about 5 scan starts per 30 s.
- Windows scans in `ScanningMode=Active`, because the token is in the scan response.

### Connecting
- Always connect from a fresh scan result, no older than about 10 s.
- Never keep a pending connect, `MaintainConnection` or `retrievePeripherals` across scans. Peers advertise from rotating random addresses and there is no bonding, so no IRK exists to resolve a new address. A saved handle dies at the next rotation.
- Platform specifics:
  - **Windows:** `FromBluetoothAddressAsync(addr, BluetoothAddressType)`, using the address type from the received advert (overload available since 10586). Set `MaintainConnection=true` only after Ident succeeds, and dispose `BluetoothLEDevice` and `GattSession` when the link closes.
  - **iOS:** `connect()` only from `didDiscover`, and `cancelPeripheralConnection` after a 10 s timeout, because iOS connects never time out on their own.
  - **Android:** `autoConnect=false` and `TRANSPORT_LE`. Stop the scan before `connectGatt` and resume it after Ident, within the throttle budget.

### Dial rule
- A device dials only when a matching token or a tokenless Ident points at a candidate.
- If the token matches, dial when `DialDecision`/`DeviceOrder` says so (the larger key dials). Otherwise wait, and `DialFallback` lets the device dial after 8 s and then every 30 s.
- Windows (central only) always dials whatever the key order, since the peer cannot dial it.
- **Tokenless** advertisers (iOS foreground peripheral, or a scan response that wasn't received):
  - When at least one candidate exists, try Ident at most once per 2 min per advertising address.
  - The key order can't apply, because identity is unknown before the dial. A double link is resolved by the existing duplicate-link takeover in register.
- Dials go through the existing `connectingTo` reservation.
- BLE is never used for pairing or for strangers.

### Back to IP
- **Precedence**, new in all four apps' register:
  - A proven IP link replaces a BLE link as the active link at once, so all new lines go over IP.
  - A BLE link never replaces a live IP link.
  - Today the newest link always wins, and that changes.
- The replaced BLE link moves to a **draining** slot outside the connection map and gets no new lines. It closes when both of these hold:
  - its in-flight line has finished, and
  - the IP link has stayed up 30 s.
- A hard close follows 60 s after the IP link proved itself.
- If the IP link dies while BLE is still draining, BLE goes back to the active slot with no reconnect. This damps flapping on weak Wi-Fi.
- Hysteresis: if IP dies within 60 s after BLE closed, BLE may come back at once, without the 20 s wait.
- While a peer is on BLE, the IP loops keep dialling every 30 s. Duplicate entries are harmless, because history keys make entries idempotent.
- **Backoff:**
  - Only Ident and handshake failures count.
  - GATT 133 and other connect errors are retried once at once; only a second failure counts.
  - After 3 counted failures, wait 60 s, then 5 min.

## 2. Roles

### Per platform (v1)

| Platform | Central | Peripheral | Background |
|---|---|---|---|
| Windows (tray, unpackaged) | Always | No (phase 2) | Runs while the process lives and the PC is awake. Assume nothing in sleep or Modern Standby. |
| Android | Yes | Yes | Inside the existing `connectedDevice` FGS when keepAlive is on; otherwise only while visible. Scans are always filtered. |
| HarmonyOS | Yes | Yes | Foreground only, like TCP today. |
| iOS | Foreground only | Foreground only, tokenless (iOS can't advertise service data) | None. `enterBackground` closes BLE links with the rest. |

### Pair matrix (v1)

| Pair | Works when | Peripheral |
|---|---|---|
| Windows ↔ Android | Android foreground, or background with keepAlive | Android |
| Windows ↔ HarmonyOS | HarmonyOS foreground | HarmonyOS |
| Windows ↔ iOS | iOS foreground | iOS (tokenless) |
| Windows ↔ Windows | Never in v1 | none |
| Android ↔ HarmonyOS | HarmonyOS foreground; Android foreground or keepAlive | Either |
| Android ↔ iOS | iOS foreground | Android preferred (its token is readable); iOS works tokenless |
| HarmonyOS ↔ iOS | Both foreground | Either |
| Android ↔ Android | Each foreground or keepAlive | Either |
| HarmonyOS ↔ HarmonyOS | Both foreground | Either |
| iOS ↔ iOS | Both foreground | Either (tokenless) |
| Anything ↔ sleeping PC | Never | none |

## 3. Advertisement and identity

### Per-device BLE key
- Each device generates a random 32-byte `K_self` with a generation number `Gen`.
- It keeps `K_self` and every `K_peer` in the same protected storage as the identity key: DPAPI on Windows, Keystore-wrapped on Android, HUKS on HarmonyOS, Keychain on iOS.
- New handshake cap `"ble"`. The keys travel in new envelopes, sent only to peers that announced the cap, so old builds never see an unknown type:
  - `ble_key {K, Gen}`
  - `ble_key_ack {Gen}`
- `ble_key` goes over **any proven session, BLE included**:
  - right after a new pairing proves itself, so BLE works from day one;
  - at the first session with an updated peer that lacks the current `Gen`.
- On unpair or block:
  - delete the removed peer's `K_peer`;
  - generate `K_self` at `Gen+1` and send it to the remaining peers.
  - Until every remaining peer has acked `Gen+1`, or 7 days have passed, the device keeps using the **previous** key for its advert token and its Ident MAC. Remaining peers that can only reach it over BLE can then still find it. The new key goes to them over that BLE link, and after the last ack the device switches over.
  - The cost: a removed device can recognise the advert for that window. It can't connect, because BLE refuses strangers and the handshake checks trust.
- Two devices can use BLE only after they have had one proven session since both updated.
- Why not derive the token from the identity key: the device id goes out in plaintext UDP beacons, so a derived token could be tracked. Static ECDH on the identity keys would reuse signing keys for key agreement and clash with CryptoKit's key types.

### Legacy advertisement (connectable, never extended)

Primary packet:

| Field | Bytes |
|---|---|
| Flags | 3 |
| Complete list of 128-bit service UUIDs: ClipLink UUID | 18 |
| **Total** | **21** |

Scan response:

| Field | Bytes |
|---|---|
| 128-bit Service Data: len, type 0x21, ClipLink UUID (16), token (6) | 24 |

- Token = `salt(3) ‖ HMAC-SHA256(K_self, "CLB1-adv" ‖ salt)[0..3]`.
- A new salt is drawn each time advertising restarts. Restart about every 10 min, but **never while a central is connecting or connected**. On Android and HarmonyOS a restart usually brings a new random address too.
- A scanner checks the token against the `K_peer` of its current candidates. The token is a hint; Ident is the check.
- The device name is never included: `setIncludeDeviceName(false)`, `includeDeviceName:false`.
- This layout needs no company id and is spec-compliant.
- Scanners need active scanning to see the scan response:
  - Windows: `Active` mode. Scan-response events arrive separately (`BluetoothLEAdvertisementType.ScanResponse`); join them to the advert by address and address type.
  - Android: scans actively by default.
  - iOS: merges the scan response into `advertisementData` in the foreground.
  - HarmonyOS: whether it requests scan responses is **TEST**. Without them, it falls back to tokenless Ident.
- iOS can't advertise service data, so iOS adverts are always tokenless.
- Privacy: the fixed 128-bit UUID marks the device as a ClipLink user wherever it goes. That is unavoidable. Tokens can't be linked across restarts unless the address also stays the same. Android and HarmonyOS rotate addresses; whether a restart always brings a new one is **TEST**.

### Ident (first bytes of the stream, before the ClipLink handshake)
Ident runs as fixed-length messages on the stream (§4), not on a separate characteristic.

1. The central subscribes to Tx, then writes `C1 = 0x01 ‖ Nc(16)`.
2. The peripheral notifies `P1 = 0x02 ‖ Np(16) ‖ HMAC(K_p, "CLB1-p" ‖ Nc ‖ Np)[0..16]`.
3. The central tries every `K_peer` of its trusted peers.
   - No match: disconnect and skip that address for 2 min.
   - Match: write `C2 = 0x03 ‖ HMAC(K_c, "CLB1-c" ‖ Np ‖ Nc)[0..16]`.
4. The peripheral identifies the central the same way.
   - Match: it notifies `P2 = 0x04`, and the ClipLink bytes follow.
   - No match within 5 s: it stops serving that connection.
     - Android drops it with `cancelConnection`.
     - HarmonyOS 26+ drops it with `GattServer.disconnect`.
     - HarmonyOS below 26 and iOS have no kick API, so the stranger holds a slot until it leaves. Accepted for v1.

After Ident:
- The ClipLink handshake runs.
- **Both** sides require `IdentityPublicKey` to equal the Ident result:
  - Dialer: `AutoDialAnswers`/`keepsAnswer`/`dialAnswer`/`AutoDialGate`.
  - Acceptor: the same check, plus `acceptsStrangers=false` on every BLE inbound `PeerConnection.create`.
- Ident is a privacy and anti-spam gate. Authentication is still the ECDSA handshake.
- Strangers never see `IdentityPublicKey`.
- Peers are never identified by BLE address.

## 4. Link

### GATT service
The UUIDs below are placeholders. Generate one random base UUID once and record it in `docs/protocol.md`.

| Name | UUID | Properties | Permissions |
|---|---|---|---|
| Service | `7c1e0000-5b9a-4f2e-9d3c-2a61c8e4b107` | primary | |
| Rx (central → peripheral) | `7c1e0002-…` | WriteWithoutResponse only | open |
| Tx (peripheral → central) | `7c1e0003-…` | Notify | open |

- Rx and Tx are shared by every connected central. All stream, segment and Ident state on the peripheral is **per connection**:
  - Android: keyed by `BluetoothDevice`; notify with `notifyCharacteristicChanged(device, …)`.
  - HarmonyOS: keyed by `deviceId`; notify per `deviceId`.
  - iOS: keyed by `CBCentral` (taken from `CBATTRequest.central`); `updateValue(…, onSubscribedCentrals: [c])`.
  - Never broadcast a notification. `protocol.md` states this.
- Permissions:
  - Every attribute and CCCD is open: Android `PERMISSION_READ|WRITE`, HarmonyOS `{read:true, write:true}`, iOS `.readable/.writeable`.
  - Never use encrypted, MITM or signed permissions, or `WRITE_TYPE_SIGNED`.
  - Never call `createBond`.
- Android advertising sets use `setDiscoverable(false)`, guarded on `SDK_INT`. It is a recent API: confirm the level in the reference before coding. Its interop is **TEST**.
- Discovery:
  - Rediscover services on every connection (Windows `BluetoothCacheMode.Uncached`, `GetGattServicesForUuidAsync`).
  - Clients touch only the ClipLink service.

### Stream start order
1. The central connects, discovers, negotiates MTU, and subscribes to Tx.
2. The central sends C1.
3. The peripheral opens that connection's stream only after it has seen the subscription:
   - Android: `onDescriptorWriteRequest` on the CCCD.
   - HarmonyOS: `descriptorWrite`.
   - iOS: `didSubscribeTo`.
4. P1 is sent only after that.

So the peripheral's first bytes can't be lost to a missing subscription.

### MTU and PHY
- Android: `requestMtu(517)`, then use `onMtuChanged`. HarmonyOS: `setBLEMtuSize(517)`, then wait for `BLEMtuChange`. Windows and iOS can't set the MTU.
- Segment size = `min(V, 512) − 1` header byte, where `V` is the largest value the platform accepts:
  - iOS: `maximumWriteValueLength(.withoutResponse)` or `CBCentral.maximumUpdateValueLength`.
  - Windows: `GattSession.MaxPduSize − 3`.
  - Android and HarmonyOS: negotiated MTU − 5.
  - Before the exchange finishes, `V = 20`.
- Re-read `V` before each segment, because Windows `MaxPduSizeChanged` can fire mid-stream.
- 2M PHY: Android `setPreferredPhy`; HarmonyOS `setPhy` (@23, check with `readPhy`). Windows and iOS decide on their own.
- High priority while the outbox has lines, then balanced:
  - Android: `requestConnectionPriority(HIGH)`, then `BALANCED`.
  - HarmonyOS: `updateConnectionParam` (@22).
  - Windows: `RequestPreferredConnectionParameters(ThroughputOptimized)` waits on the optional TFM raise to 22000.

### Segment layer (small, identical everywhere)
Each packet is `header(1) ‖ payload`. Bits 7..6 give the type, bits 5..0 a DATA sequence number:

| Type | Meaning |
|---|---|
| `00` DATA | Stream bytes. The sequence number counts DATA only, mod 64. |
| `01` | Reserved (credit-based flow control, if measurements show it is needed). |
| `10` CLOSE | 1 reason byte. Sequence bits are 0. |
| `11` | Reserved. |

- The receiver keeps a reorder buffer of up to 8 segments. It sends CLOSE and drops the link when:
  - a gap outlasts 2 s, or
  - a segment falls outside the window, or
  - its unread buffer passes 4 MiB.
- There is no retransmit. The link layer is reliable on one connection. Losses still happen (app-queue overflow, some Android stacks silently dropping write-without-response under pressure), and the sequence number detects them. The upper layer reconnects and v2 history sync repairs the gap.
- Sender backpressure comes from the OS:
  - Android: wait for `onNotificationSent`; back off on `ERROR_GATT_WRITE_REQUEST_BUSY`; one GATT op at a time.
  - iOS: `canSendWriteWithoutResponse`, `peripheralIsReady(toSendWriteWithoutResponse:)`, `peripheralManagerIsReady(toUpdateSubscribers:)`.
  - Windows: await each `WriteValueWithResultAsync`.
  - HarmonyOS: one serial op queue, retry on 2900011.

### Mapping onto the existing stack
- The BLE central is the dialer and the peripheral is the acceptor. That keeps the iOS order: the acceptor writes first, and the iOS dialer reads first.
- After Ident, the stream carries exactly the TCP bytes, `\n` or `\r\n` lines included.
- Fixes needed:
  - **Windows:** `lastActivityAt` updates on any bytes read, not only complete lines.
  - **Windows:** the heartbeat skips a ping when a send already holds the semaphore (`TryWait(0)`), instead of queuing behind a long line.
  - Android, HarmonyOS and iOS already count partial bytes.
  - The 10 s handshake timeout is fine (about 1 KB per line).
  - Pings of about 60 bytes every 3 to 5 s are fine.
- A BLE link passes `null`/`nil` as its address to `HandleNewConnection`/`handleNewConnection`, so nothing reaches the trust store's address field. The device list shows a Bluetooth icon in place of the address.
- Radio and power changes rebuild the scanner, advertiser and server:
  - Windows: `Radio.StateChanged`, and resume from sleep.
  - Android: `ACTION_STATE_CHANGED`.
  - HarmonyOS: `access.on('stateChange')`.
  - iOS: `centralManagerDidUpdateState`/`peripheralManagerDidUpdateState`.

## 5. Size policy and scheduling

Each link exposes `Transport = Tcp | Ble`. One `LinkPolicy` per app decides what may go on a link. It is checked where caps are checked today (Windows `ClipboardSync` and history sends, Android `SyncManager`, HarmonyOS `SyncManager.offerable`/`HistorySync`, iOS `mayOffer`) **and** when answering `history_request`, because a peer may ask for keys it learned elsewhere.

- **Text:** always.
- **Images:** raw size ≤ the link's cap.
  - The cap is `clamp(rate × 40 s / 1.8, 128 KiB, 2 MiB)`.
  - `rate` is an EWMA of this link's measured send throughput, taken from lines of 16 KB or more.
  - Until a measurement exists, the cap starts at 1 MiB, or at the last rate measured for this peer in this app run. At 50 KB/s, 1 MiB takes about 37 s.
  - A slow pair, such as an iPad at about 8 KB/s, ends up with a small cap on its own.
  - The receiver doesn't enforce the cap; it accepts anything under `maxLineBytes`.
  - Receivers can't re-encode, because entries are signed and keyed by content. A smaller copy can only come from the origin device, which is a separate feature.
- **Files, `file_chunk`, `file_request`:** never over BLE.
- **History on BLE:**
  - `history_head` lists text keys plus at most the newest image that fits the cap.
  - `history_batch` replies carry text in batches up to 4 KiB (the newest text always), and images one per line.
  - When IP returns, the new link's head lists everything and the peer fetches the rest.
- **Outbox:** each BLE link has a two-lane outbox with one line in flight.
  - The **live** lane holds new entries, deletes, unpair and the key envelopes.
  - The **history** lane holds history replies and `history_head`.
  - The live lane always drains first, so fresh text waits at most one line, never a whole backlog. A line already in flight still blocks; at the cap that is up to about 40 s, which is accepted.

## 6. Permissions, onboarding and background

UI rule: an icon plus a one-word label and an allow pill. No subtitles or helper text.

**Windows**
- No prompt and no manifest; the app is unpackaged and full trust.
- Settings gets a Bluetooth sub-page modelled on `AutoConnectPage`: a toggle, plus icon states for radio off and no LE adapter.
- Radio state comes from `BluetoothAdapter.GetDefaultAsync()` and `GetRadioAsync()`.
- The tray process hosts everything; no background registration is needed.

**Android**
- Manifest: `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_CONNECT`, `BLUETOOTH_ADVERTISE`, `uses-feature bluetooth_le required=false`. minSdk 31 means no location permission.
- `PermissionRow.Bluetooth`, an icon in `OnboardingIcons.kt`, and `rememberBluetoothAsk()` using `RequestMultiplePermissions`.
- When Bluetooth is off, tapping the state icon fires `ACTION_REQUEST_ENABLE`.
- The existing `connectedDevice` FGS covers BLE.

**HarmonyOS**
- `ohos.permission.ACCESS_BLUETOOTH` in `module.json5`, with a reason resource and `usedScene`.
- A third pill in `PermissionsStep.ets`, backed by `BluetoothPermission.ets`, which copies the `PasteboardPermission.ets` pattern.
- The toggle lives in `DeviceSettings.ets`.
- Foreground only.

**iOS**
- `INFOPLIST_KEY_NSBluetoothAlwaysUsageDescription` in `project.pbxproj`. No `UIBackgroundModes` change and no state restoration in v1.
- A third row in `PermissionsStep.swift` with the SF Symbol `antenna.radiowaves.left.and.right`.
- `allowBluetooth()` creates the `CBCentralManager`, which shows the prompt, and reads `CBManager.authorization`.
- BLE starts in `enterForeground` and stops in `enterBackground` together with TCP.

## 7. Implementation plan per app

### Shared, done first
- `docs/protocol.md` gets a "BLE transport" section covering:
  - the UUIDs and the advert and scan-response layout;
  - the token and the Ident messages;
  - the segment header and reorder rules;
  - the per-connection rule;
  - the stream start order;
  - the `ble` cap, `ble_key`/`ble_key_ack` and the key-rotation grace;
  - the size policy and the outbox lanes.
- `docs/ble-vectors.json` holds fixed vectors for the token, Ident MACs, segment encode/decode and reorder cases. All four test suites use them.

### Windows (`windows/ClipLink`)
1. `Engine/Networking/ILinkTransport.cs` with `Stream`, `RemoteLabel`, `Kind`, `PeerHungUp()` and `Close()`. `TcpLinkTransport.cs` wraps `TcpClient`. `PeerConnection.CreateAsync` takes `ILinkTransport`.
2. Heartbeat fixes: activity on any bytes read; the ping skips when a send is busy.
3. Pure pieces in `Engine/Ble/`: `BleUuids.cs`, `SegmentCodec.cs`, `ReorderBuffer.cs`, `AdvertToken.cs`, `BleIdent.cs`, `BleFallbackPolicy.cs` (candidates, duty cycle, backoff, hysteresis). In `Engine/Networking`: `LinkPolicy.cs`, `LinkRate.cs`, `LinkOutbox.cs`.
4. `Engine/Identity/BleKeyStore.cs` (DPAPI), plus the `ble` cap, `ble_key` and `ble_key_ack` in `Wire.cs`/`HandshakeMessage.cs`.
5. `Engine/Ble/BleStream.cs`: a `Stream` over the segment layer, using `System.IO.Pipelines`.
6. `Engine/Ble/WinBleCentral.cs`:
   - Active watcher with a UUID filter, joining scan responses by address.
   - `FromBluetoothAddressAsync(addr, type)` from a fresh result.
   - Uncached discovery, CCCD before C1, write-without-response.
   - `MaintainConnection` only after Ident.
7. `Engine/Ble/BleRadioWatch.cs`: `Radio.StateChanged` and resume-from-sleep rebuilds.
8. `ClipLinkEngine.Ble.cs` (partial):
   - a loop started in `TryRun` and cancelled by `stopping`;
   - dials through `connectingTo`;
   - `HandleNewConnection(conn, null)` with `acceptsStrangers=false`;
   - `RegisterConnection` gets the IP-beats-BLE rule and the draining slot.
9. UI: `BluetoothPage.xaml(.cs)`, and a Bluetooth icon in the device row.
10. Optional: raise the TFM to `net10.0-windows10.0.22000.0` for connection parameters and PHY, behind `ApiInformation` guards. Min OS stays 17763.

Tests:
- `ClipLink.Tests`: vectors, reorder, policy, rate, outbox lanes.
- `ClipLink.EngineTests`, two engines over an in-memory `BleStream` pair:
  - handshake and Ident mismatch;
  - entry sync and the image cap;
  - history filtering on `history_request`;
  - IP replaces BLE with draining and promote-back;
  - BLE never replaces IP.

### Android (`mobile/android/ClipLink`)
1. `net/ByteChannel.kt` (input, output, `setReadTimeout`, `close`, `remoteLabel`, `kind`) and `net/TcpByteChannel.kt`. `PeerConnection.create` takes `ByteChannel`, and `PeerLink` gains `transport`.
2. Pure pieces in `ble/`: `BleUuids`, `SegmentCodec`, `ReorderBuffer`, `AdvertToken`, `BleIdent`. Also `engine/BleFallback.kt`, and `net/LinkPolicy.kt`, `LinkRate.kt`, `LinkOutbox.kt`.
3. `store/BleKeyStore.kt` (Keystore-wrapped), plus the cap and envelopes in `Protocol.kt`.
4. `ble/` I/O pieces:
   - `BleByteChannel.kt`
   - `GattOpQueue.kt`
   - `BleGattClient.kt`: `connectGatt` branched for API 37+, `TRANSPORT_LE`, MTU/PHY/priority, `close()` on failure, one retry on 133.
   - `BleGattServer.kt`: per-device state, subscription gate, `cancelConnection` on Ident timeout.
   - `BleAdvertiser.kt`: legacy advertising set, scan-response service data, guarded `setDiscoverable(false)`, salt restart skipped while connected.
   - `BleScanner.kt`: filtered, duty-cycled, throttle-aware, paused during connect.
5. `engine/BleController.kt`, tied to `start`/`onBackground`/keepAlive and rebuilt on `ACTION_STATE_CHANGED`. `ClipLinkEngine` only wires it in. `SyncManager.registerConnection` gets the precedence rule and the draining slot.
6. Manifest permissions; `PermissionRow.Bluetooth`, `rememberBluetoothAsk`, icon; a settings toggle.

Tests: JVM tests for the pure pieces against the vectors; `PeerFramingTest`/`InteropTest` cases over a loopback `BleByteChannel`; an `OnboardingFlow` row test.

### HarmonyOS (`mobile/harmonyos/entry`)
1. Widen `TcpLike` to transport-neutral types (`onBytes(ArrayBuffer)`, `send(string | ArrayBuffer)`) and update the two TCP adapters.
2. Pure pieces in `ets/ble/`: `BleUuids`, `SegmentCodec`, `ReorderBuffer`, `AdvertToken`, `BleIdent`. Also `networking/BleFallback.ets`, `LinkPolicy.ets`, `LinkRate.ets`, `LinkOutbox.ets`.
3. `identity/BleKeyStore.ets` (HUKS), plus the cap and envelopes in `PeerCaps.ets`/`SyncProtocol.ets`.
4. `ble/` I/O pieces:
   - `BleLinkAdapter.ets`, which implements `TcpLike`.
   - `BleGattClient.ets`: op queue, 2900011 retry, MTU 517, guarded `setPhy`.
   - `BleGattServer.ets`: per-deviceId state, subscription gate, `disconnect` on API 26+.
   - `BleAdvertiser.ets` and `BleScanner.ets`.
5. `ble/BleController.ets`, started and stopped by the existing `aboutToAppear`/`onPageShow`/`aboutToDisappear` hooks plus `access.on('stateChange')`.
   - `Index.ets` only gets wiring: `handleNewConnection(conn, null, …)` and `acceptsStrangers=false`.
   - `SyncManager.registerConnection` gets the precedence rule.
6. The `module.json5` permission and reason; `BluetoothPermission.ets`; the third pill; the `DeviceSettings` toggle.

Tests: `entry/src/test` for the pure pieces against the vectors, and the `LineChannel` test over a loopback `BleLinkAdapter`.

### iOS (`mobile/ios/ClipLink`)
1. `Shared/Core/Net/ByteStream.swift` and `NWByteStream.swift`. `PeerLink` drives a `ByteStream`, and gains `PeerLink.attach(stream:direction:)`. `remoteAddress` is nil for BLE.
2. Pure pieces in `Shared/Core/Ble/`, matching the other apps. `LinkPolicy` hooks into `mayOffer` and the history reply path.
3. `BleKeyStore` (Keychain), plus the cap and envelopes in `WireModels`.
4. `BleGattStream.swift`, `BleCentral.swift` (fresh-scan connects, 10 s connect timeout) and `BlePeripheral.swift` (tokenless; per-`CBCentral` state).
5. `SyncEngine+Ble.swift`, with the same foreground lifecycle as TCP. `register()` gets the precedence rule.
6. The pbxproj key, the onboarding row and the Me toggle.

Tests: XCTest against the shared vectors. None of this can be compiled until a Mac exists.

### Order of work
1. Shared docs and vectors.
2. Windows central and Android, tested JENNIE ↔ tablet.
3. HarmonyOS, tested with SGT-AL10 against JENNIE and the tablet.
4. iOS last.

Each step lands on a feature branch and merges to the test branch, not main.

### Phase 2 (not in v1)
- **Windows peripheral.** Unlocks Windows ↔ Windows and a background-iPhone central. Before any code, test on JENNIE:
  - Does `IsDiscoverable=false` still put the UUID in the advert, and do phone UUID filters match? If not, the choice is the PC-name leak or no peripheral.
  - Does `GattServiceProvider` advertise from the public address? If so, the PC is trackable.
  - Gate on 18362 for `ServiceData`.
  - Notify per `GattSubscribedClient`, keep state per `GattSession`, and handle `WriteRequested` serially.
  - It can't kick a stranger.
- **iOS background central.** Needs the `bluetooth-central` mode and restoration. In the background iOS can only receive into history, and peer pings would wake the app every few seconds.
- **L2CAP CoC** between phones.
- **HarmonyOS `bluetoothInteraction` continuous task.**

## 8. Risks and real-device tests

What will not work in v1:
- Windows ↔ Windows.
- iOS in the background, or after a force-quit.
- HarmonyOS in the background.
- A sleeping PC.
- Files, and images over the link cap, until IP returns.
- Devices that haven't had a session since both updated.

Tests on JENNIE, the Android tablet and SGT-AL10:
1. **Windows unpackaged smoke test:** does `BluetoothLEAdvertisementWatcher` in Active mode, plus GATT client calls, work from the unpackaged WinUI 3 process with no consent prompt?
2. **No pairing prompts**, for every pair and direction: JENNIE→tablet, JENNIE→SGT-AL10, tablet↔SGT-AL10.
   - Include the OS's own GATT services on the phones (Fast Pair, wearable and Find-type services). Windows itself may enumerate or read them on connect.
   - Include Android `setDiscoverable(false)` interop.
3. **Scan response:** does each scanner, HarmonyOS above all, receive the service-data token? Log scan records in debug builds.
4. **Address rotation:** does every advert restart bring a new address on Android and HarmonyOS?
5. **Throughput** in both directions per pair:
   - log the MTU, segment size `V`, PHY and KB/s;
   - check the rate-based cap against real screenshots.
6. **Ordering and loss:** do reorder or gap closes ever fire on the HarmonyOS server callbacks or under Android write pressure? This decides whether the reserved credit type is needed.
7. **Heartbeat** on every app during a line near the cap, after the Windows fixes.
8. **Precedence:** IP takeover with draining, promote-back when IP dies, no flapping. Also both phones dialling at once.
9. **Android survival:** whether the OEM battery manager kills the FGS, the rate of GATT 133, and scan throttling under the duty cycle.
10. **Coexistence:** 2.4 GHz Wi-Fi and BLE on one combo chip on a client-isolation network.
11. **Battery** with one trusted device away for days: the duty cycle and the 24 h advert rule.
12. **Squatting:** a stranger central holding a HarmonyOS (below 26) or iOS peripheral slot.
13. **iOS, once a Mac exists:**
    - iOS 26 / iPhone 17 advertising regressions;
    - an iPad at about 8 KB/s (the cap should shrink on its own);
    - whether a Windows central triggers ANCS/AMS prompts.
14. **Unknown caps:** confirm every app ignores unknown caps.

## Critique points not adopted as written
- **6 (scanner-side n-1 key):** a scanner only holds the key it was sent, so it can't use a generation it never received. The grace has to sit on the advertiser and Ident side: keep using the previous key until the acks arrive, and allow `ble_key` over BLE. Adopted in that form.
- **12 (address-type overload "19041+"):** `FromBluetoothAddressAsync(addr, BluetoothAddressType)` has existed since 10586. Adopted; only the version is corrected.
- **15 (subtract 5 everywhere):** iOS `maximumWriteValueLength`/`maximumUpdateValueLength` and Windows `MaxNotificationSize` already report value length, so −5 applies only where a raw MTU is read. For Windows `MaxPduSize`, −3 is the ATT rule.
- **17 (credits):** dropped from v1 as suggested, but type `01` stays reserved, so credits can be added without a format break if test 6 shows overruns.
- **22 (advertise only for peers seen in the last N hours):** on its own, this drops the main case: a PC returning after days to an isolated network. Kept, with a foreground exception.
- **3, 4, 21, 29 (Windows peripheral issues):** valid, but they apply only to phase 2 now that Windows is central-only in v1. They are recorded in the phase 2 entry.
