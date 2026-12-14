# BLE wire format

Every byte the Bluetooth LE fallback puts on air, so that all apps match. The design and the reasons behind it are in [ble-fallback-design.md](ble-fallback-design.md). The test vectors are in [ble-vectors.json](ble-vectors.json), made by [tools/ble_vectors.py](tools/ble_vectors.py) (`python docs/tools/ble_vectors.py` from the repo root). Every app's tests check its code against that file.

Points the design left open are marked **decided in spec**.

Conventions: hex is lowercase. `‖` joins byte strings. `[a..b]` is bytes a up to, not including, b. Text labels are ASCII with no terminator. HMAC is HMAC-SHA256.

## 1. UUIDs

| Name | UUID | Properties | Permissions |
|---|---|---|---|
| Service | `81060000-e6c4-4609-9a54-2464ab7bfe69` | primary | |
| Rx, central to peripheral | `81060002-e6c4-4609-9a54-2464ab7bfe69` | Write (0x08) and Write Without Response (0x04) | open |
| Tx, peripheral to central | `81060003-e6c4-4609-9a54-2464ab7bfe69` | Notify (0x10) only | open |
| Tx CCCD | `00002902-0000-1000-8000-00805f9b34fb` | | open (read and write) |

- The base was drawn at random once (**decided in spec**, replacing the design's placeholder). The service, Rx and Tx differ only in bytes 2 and 3.
- No attribute needs encryption, authentication, MITM or signing. Nothing ever calls `createBond` or pairs.
- Rx has no Read. It takes writes with and without response (section 7). Tx has no Read and no Indicate.
- In an advert a 128-bit UUID goes little-endian, the string's 16 bytes reversed: `69fe7bab6424549a0946c4e600000681`.

## 2. Advert

Legacy, connectable, scannable. Never extended. No device name, no TX power, no manufacturer data.

**Primary packet, 21 bytes:**

| Bytes | Value | Meaning |
|---|---|---|
| 0..3 | `02 01 06` | Flags: LE General Discoverable, BR/EDR not supported |
| 3..21 | `11 07` ‖ service UUID (LE) | Complete list of 128-bit service UUIDs |

Android and HarmonyOS write the flags themselves for a connectable advert. Apps don't add them by hand. Scanners must not require the flags value to be exactly `06`.

**Scan response, 24 bytes:**

| Bytes | Value | Meaning |
|---|---|---|
| 0 | `17` | Length 23 |
| 1 | `21` | Service Data, 128-bit UUID |
| 2..18 | service UUID (LE) | |
| 18..24 | token (6) | |

Through platform APIs the service data value is just the 6 token bytes (Android `addServiceData(ParcelUuid, token)`, HarmonyOS `serviceData: [{serviceUuid, serviceValue: token}]`). On Windows the data section of type `0x21` holds UUID (LE) ‖ token, 22 bytes.

A scanner reads a token only when the service data UUID is the ClipLink UUID and the value is exactly 6 bytes. Anything else is treated as tokenless.

**Windows peripheral advert.** A Windows PC advertises through `GattServiceProvider.StartAdvertising` with `IsConnectable` and `IsDiscoverable` true and `ServiceData` = its 6-byte token (section 4). Windows builds the packets itself, so they don't follow the tables above:

- The advert holds Windows' own flags (seen: `1a`) and the UUID lists Windows chooses, which may include other apps' GATT services (seen: `0x180A` and a third-party 128-bit UUID), plus a `0x21` section with the ClipLink UUID (LE) ‖ token. Advert and scan response together, as a scanner reports them, for example:

  ```
  02 01 1a                                   flags
  03 03 0a18                                 16-bit UUIDs: 0x180A
  11 07 24e67fa88ab71c8e7d423e7ecd501d3e     128-bit UUIDs: another app's service
  17 21 69fe7bab6424549a0946c4e600000681     service data: ClipLink UUID (LE)
        a1b2c36a8b76                         token
  ```

- **The ClipLink UUID may be missing from every UUID list.** Scanners find a PC by its `0x21` section, not by a UUID list or a scan filter on the service UUID.
- The PC name goes in the scan response; scanners ignore it.
- The address is a rotating private address. Neither side may rely on it staying the same, and the PC never reads its own.
- Without `ServiceData` Windows puts every published service's UUID in the advert, which overflows 31 bytes: the status stays `Aborted` and nothing goes on air. With it the advert is on air and connectable even while the status reads `Aborted` (or `StartedWithoutAllAdvertisementData`), so those count as running. Only a `StartAdvertising` that throws is a failure. A lost advert also reads `Aborted`, so the PC restarts it on radio on, on resume, and every 60 s while it reads `Aborted` with no central connected.
- A PC with no key in use doesn't advertise.

**Reading service data.** HarmonyOS `ScanResult.serviceDataMap` reports 128-bit service data under a wrong key (the 16-bit form `81060000-0000-1000-8000-00805F9B34FB`). A HarmonyOS scanner reads the token from the raw bytes (`ScanResult.data`, advert and scan response joined) by walking the length-type sections for a `0x21` one, and falls back to the map. On Windows the `0x21` data section already holds UUID ‖ token. A phone scanner uses one empty filter (`[{}]`; an empty array is refused) and keeps a connectable result only if it carries a ClipLink token, or, for a phone that advertises properly, has the ClipLink UUID in its UUID list (tokenless).

## 3. BLE key

- `K_self`: 32 random bytes from a CSPRNG. `Gen`: unsigned 32-bit, the first key is 1, each new key is the previous `Gen + 1`.
- The handshake `Caps` list gets the name `ble`. Key envelopes go only to a peer whose handshake named `ble`, inside the encrypted session like any envelope.

```json
{"Type":"ble_key","Payload":"{\"Key\":\"<Base64 of 32 bytes, standard alphabet, padded>\",\"Gen\":1}"}
{"Type":"ble_key_ack","Payload":"{\"Gen\":1}"}
```

- A receiver drops a `ble_key` whose `Key` doesn't decode to exactly 32 bytes or whose `Gen` isn't an integer from 1 to 2^32−1. It doesn't ack it.
- **Receiver keeps two keys per peer (decided in spec).** On a valid `ble_key` that differs from its current one (key or `Gen`), it moves the current one to *previous* and stores the new one as *current*, then sends `ble_key_ack` with that `Gen`. It acks a repeat of its current key too, and changes nothing. It doesn't compare `Gen` values, so a peer that was reinstalled and starts again at 1 still gets through. The previous key is forgotten 8 days after it was replaced. Token and Ident checks try both. Without this, a peer that acked `Gen+1` couldn't find a device still advertising with `Gen` during the grace window.
- **Sender.** It records, per peer, the last `Gen` that peer acked. It sends its newest key at the first proven session (TCP or BLE) where that record isn't the newest `Gen`, and again at each later session until acked.
- **Key in use.** The device advertises and signs Ident with its newest key once every trusted peer whose last handshake named `ble` has acked it, or 7 days after it was made, whichever comes first. Until then it uses the key before it. With only one key ever made, that key is in use.
- On unpair or block: delete that peer's keys, make a new `K_self` at `Gen+1`, send it to the rest.

## 4. Token

```
salt  = 3 random bytes, drawn each time advertising starts or restarts
token = salt ‖ HMAC(K_inuse, "CLB1-adv" ‖ salt)[0..3]
```

- **No time slot (decided in spec).** The token changes only when the salt does, at each advert restart, about every 10 minutes and never while a central is connecting or connected. A clock-based token would need synced clocks and gains nothing over a fresh salt.
- A scanner matches a token against `HMAC(K, "CLB1-adv" ‖ token[0..3])[0..3] == token[3..6]` for each key (current and previous) of each BLE candidate. A match is a hint. Ident is the check.
- Vector: key `00..1f`, salt `a1b2c3`, token `a1b2c36a8b76`.

## 5. Ident

The first bytes of the stream in each direction (section 7), before the ClipLink handshake. Fixed lengths, so a reader takes exactly that many bytes.

| Msg | From | Length | Bytes |
|---|---|---|---|
| C1 | central | 17 | `01` ‖ Nc(16) |
| P1 | peripheral | 33 | `02` ‖ Np(16) ‖ HMAC(K_p, "CLB1-p" ‖ Nc ‖ Np)[0..16] |
| C2 | central | 17 | `03` ‖ HMAC(K_c, "CLB1-c" ‖ Np ‖ Nc)[0..16] |
| P2 | peripheral | 1 | `04` |

- `Nc`, `Np`: 16 fresh CSPRNG bytes per connection.
- `K_p`, `K_c`: each side's key in use (section 3).
- The central checks P1's MAC against every key (current and previous) of its trusted peers that hold a BLE key. If a token matched, that peer goes first. The peripheral checks C2 the same way. MACs are compared in constant time.
- A wrong first byte or a MAC that matches no key fails Ident.
- **Timeouts (decided in spec).** The peripheral needs a good C2 within 5 s of the connection. The central needs P1 within 5 s of sending C1 and P2 within 5 s of sending C2. On timeout or failure the side that notices may send CLOSE with reason 4 and then drops the link. The central skips that address for 2 min.
- After P2 the stream carries ClipLink bytes. Both sides then require the handshake's `IdentityPublicKey` to be the device Ident found.

Vectors: K_p `00..1f`, K_c `20..3f`, Nc `40..4f`, Np `50..5f`:
- C1 `01404142434445464748494a4b4c4d4e4f`
- P1 `02505152535455565758595a5b5c5d5e5f32d10b1c26c8cd06dc8f89e4b92dcf73`
- C2 `0377f25c48ce5cf4cff61b1a522e9416ec`
- P2 `04`

## 6. Segments

Every Rx write and every Tx notification is one packet: `header(1) ‖ payload`.

```
header bit 7..6  type
header bit 5..0  sequence (DATA only)
```

| Type | Header | Payload |
|---|---|---|
| `00` DATA | `00`–`3f` | 1 to max stream bytes |
| `01` reserved | `40`–`7f` | receivers ignore the packet |
| `10` CLOSE | `80` | 1 reason byte |
| `11` reserved | `c0`–`ff` | receivers ignore the packet |

**Size.** `max = min(V, 512) − 1`, where V is the largest value the platform takes:

| Platform | V |
|---|---|
| Windows central (Rx writes) | `GattSession.MaxPduSize − 3` |
| Windows peripheral (Tx notifications) | `GattSubscribedClient.MaxNotificationSize` of that central |
| Android, HarmonyOS | negotiated ATT MTU − 5 |
| iOS | `maximumWriteValueLength(.withoutResponse)` or `CBCentral.maximumUpdateValueLength` |
| Before the MTU exchange ends | 20 |

The sender reads V again before each packet. Each side uses V only for what it sends; a receiver takes any packet the link delivers, so on Rx the packet size is the central's choice.

**Sequence.** Each direction of each connection has its own DATA counter. It starts at 0 with the first Ident byte and goes up by 1 per DATA packet, mod 64. CLOSE and reserved packets don't count.

**Sender (decided in spec).**
- Never sends an empty DATA packet.
- Cuts the outgoing bytes into packets of `max` bytes. Packet edges don't have to line up with Ident messages or lines. A sender may send a short packet at the end of a message or line, or pack the next one in. Receivers never rely on edges.
- Sends a CLOSE header with sequence bits 0.
- May have several packets in flight at once, as long as it starts them in sequence order and keeps at most 8 not yet taken by the platform, so a platform that delivers them out of order stays inside the receiver's window. A packet the platform refuses leaves a hole, so the sender then sends CLOSE (after the packets still in flight) and drops the link. Windows (Tx notifications) keeps 4 in flight; every other sender keeps 1.

**Receiver.** It keeps `next`, the sequence it expects (0 at start), and parks up to 8 segments.
- Let `d = (seq − next) mod 64` for a DATA packet.
  - `d = 0`: deliver it, add 1 to `next`, then deliver parked segments while `next` is parked.
  - `1 ≤ d ≤ 8` and `seq` not parked yet: park it.
  - anything else, including a seq already delivered or already parked: CLOSE reason 2.
- **Gap timer (decided in spec).** It starts when a segment is parked and none were parked before. When `next` moves and segments are still parked, it restarts from that moment. When nothing is parked, it stops. If it runs over 2000 ms (2001 ms or more), CLOSE reason 1. Check it on a timer and before each packet.
- If the bytes delivered and not yet read, plus the parked payloads, go over 4 MiB (4,194,304 bytes): CLOSE reason 3.
- A zero-length packet, or a DATA header with no payload: CLOSE reason 5 (**decided in spec**).
- A CLOSE packet: the stream ends. Bytes already delivered stay readable, then the reader sees end of stream. Parked segments and everything after the CLOSE are dropped. A CLOSE with no reason byte counts as reason 0. Extra bytes and any sequence bits in a CLOSE header are ignored.
- Data that arrives on Rx before the central subscribed to Tx is handled as usual. The peripheral only holds back its own notifications (section 7).

**CLOSE reasons:**

| Byte | Meaning |
|---|---|
| `00` | Normal: shutting down, or replaced by an IP link |
| `01` | Gap ran over 2 s |
| `02` | Sequence outside the window |
| `03` | Unread data over 4 MiB |
| `04` | Ident failed or timed out |
| `05` | Bad packet |

Unknown reason bytes mean the same as `00`. Whoever sends CLOSE then drops the link: the central disconnects, the peripheral stops serving that connection (and disconnects it on HarmonyOS API 26 and later, Android `cancelConnection`). CLOSE is best effort: a dropped GATT connection without one also ends the stream.

## 7. Stream start

1. The central connects from a scan result no older than about 10 s, discovers services uncached, asks for MTU 517 where it can, and writes `01 00` to the Tx CCCD.
2. Once that write succeeds, the central sends C1.
3. The peripheral keeps a separate state for each connected central (Android `BluetoothDevice`, HarmonyOS `deviceId`, iOS `CBCentral`). It notifies only that central, never all subscribers.
4. The peripheral sends nothing (no P1) until that central has written the CCCD with the notify bit set. It may read C1 before then.
5. P1, C2, P2 as in section 5, then the ClipLink bytes.

**Rx writes (decided in spec).** A peripheral MUST accept Rx writes both with response (ATT Write Request) and without (Write Command): its Rx characteristic has both the Write and the Write Without Response properties. For a write with response it answers success once it has taken the value, and answers even for a connection it ignores (after CLOSE, say), so the central never waits on it; if it could not take the value it answers with an error, and the central sends that packet again. A central SHOULD write Rx with response, one packet in flight, and MUST do so on HarmonyOS: there a write without response can be dropped by the stack while its promise still resolves (hilog `GattStatusFromService ... status: -19`). In the field a fresh link's 85 KB `history_head` lost hundreds of packets that way, even spaced 15 ms apart, and the peripheral could only close on the hole, every 5 to 10 s. A refused write is sent again under the same sequence number (section 6) until it goes or the sender gives up and closes. The Windows central may keep writing without response: `WriteValueWithResultAsync` reports a write it could not send.

**Windows as the peripheral.** Windows may be the peripheral (section 10). It follows the same steps, with the same bytes and the same roles as a phone's GATT server: the central sends C1 and C2, Windows sends P1 and P2 and then writes its handshake line first. Windows-specific points (**decided in spec**):
- Each `GattSession` is one connection with its own state, sequence counters and reorder buffer. Notifications go to that session's `GattSubscribedClient` only, never to all subscribers.
- The stream opens for sending when that client appears in `SubscribedClientsChanged`. C1 written before then is kept and read as usual.
- Rx writes are fed in in arrival order. If their handlers complete out of order, the segment sequence and reorder buffer (section 6) put them back.
- The Ident clock (5 s for a good C2) starts at the first event seen from that session, an Rx write or the CCCD write, because Windows reports no connect event.
- Windows can't disconnect a central. After it sends CLOSE (for example reason 4) it drops every later packet from that session until the session closes.

## 8. ClipLink lines on the stream

- After P2 the stream carries exactly what TCP carries: UTF-8 lines ended by `\n` (readers accept `\r\n`). First the plain handshake JSON lines, then the Base64 AES-GCM lines, heartbeats included.
- The central is the dialer and the peripheral the acceptor. So the peripheral writes its handshake line first, right after P2, as on TCP.
- Lines and packets are independent. A line takes as many DATA packets as it needs, and a packet may hold the end of one line and the start of the next.
- **Small heads on BLE (decided in spec).** A `history_head` sent over a BLE link, by either side and in either role, lists only text keys, at most the newest 20 `Keys` (with their `Times`), and the 50 most recent tombstones in `Deleted`. A full head (100 keys, 500 tombstones) is about 85 KB, which held a fresh link for seconds and, in the field, was the burst that lost Rx packets (section 7). Heads over IP are unchanged. Receivers need nothing new: both lists are "at most" lists (docs/protocol.md), and the next IP link's head carries the rest. A promoted standby's delta head (10.4) keeps its own rule within the same caps.
- Example, vector `line_v20`: the 43-byte line `{"EphemeralPublicKey":"AAAA","Protocol":2}\n` at V = 20 (and sequence starting at 0) gives three packets: `007b22457068656d6572616c5075626c69634b65`, `0179223a2241414141222c2250726f746f636f6c` and `02223a327d0a`. In a real connection, Ident bytes come first and take sequence numbers 0 and up.
- What may go on a BLE link (text only: no pictures, no files) is decided above this layer. See the design's section 5.

## 9. Vectors

`ble-vectors.json` holds:

| Key | Contents |
|---|---|
| `uuids` | The UUID strings and the service UUID in advert byte order |
| `advert` | Key, salt, HMAC input, token, the full primary packet and scan response, and a key that must not match |
| `ident` | Keys, nonces, C1, P1, C2, P2, the same with a stranger's key (must fail), and each side's full Ident byte stream |
| `ble_key` | A `ble_key` and a `ble_key_ack` payload |
| `segments.segment_payload_max` | V to max payload |
| `segments.encode` | Bytes, V and first sequence to packets, with packets cut at `max` |
| `segments.close` | Each reason's CLOSE packet |
| `segments.decode` | Packet to kind, sequence, payload or reason |
| `segments.reorder` | Packets with arrival times (`t_ms`), an optional final timer check (`tick_ms`), and the bytes delivered, final `next` and close (`by` self or peer, `reason`) |
| `standby` | The `ble-standby` cap, a session key and its tag (with the tag input), a second key and tag, the `ip_lost` payload and line, and the standby limits (section 10) |

In a reorder case the receiver checks the gap timer at each step's `t_ms` before handling the packet, and again at `tick_ms` if it is not null. After a close it ignores later packets.

## 10. Hot standby

Lets a device keep a quiet BLE link to a peer open beside a working IP link, so that when IP goes the BLE link carries traffic at once. Nothing in sections 1 to 8 changes: the advert, Ident, segments, UUIDs, stream start and handshake are byte-identical, and Ident still authenticates both sides before the handshake.

### 10.1 Cap

A device that supports hot standby names `ble-standby` in its handshake `Caps` list, next to `ble`. It means:
- it parks a BLE link beside IP instead of refusing or draining it (10.4);
- it accepts dual-sent lines (10.5);
- it sends and obeys `ip_lost` (10.3);
- it sends a heartbeat ping every 3000 ms on every link (TCP and BLE).

Everything in this section applies only between two devices whose last handshakes on the link in question both named `ble-standby`. With any other peer a device keeps the old rule: it refuses a BLE link while IP is up, and drains a BLE link 30 s after IP takes over (60 s at most).

### 10.2 Session tag

Each proven link (TCP or BLE) has a tag that names its session:

```
tag = lowercase hex( SHA-256("CLB1-tag" ‖ sessionKey)[0..8] )
```

- `"CLB1-tag"` is the 8 ASCII bytes `434c42312d746167`.
- `sessionKey` is the 32-byte AES-GCM key the handshake already derives: SHA-256 of the ECDH shared secret (Windows `DeriveKeyFromHash(…, SHA256)`, HarmonyOS `sha256(sharedSecret)`). Both ends of a link hold the same key, so both compute the same tag.
- The tag is 16 lowercase hex characters. It is not secret and goes only inside sealed lines, but it is never logged together with key bytes, and key bytes are never logged.
- Vector: key `000102…1f` gives `0c69c61453a96765`.

### 10.3 `ip_lost`

An ordinary sealed line, sent on the BLE link, like every envelope:

```json
{"Type":"ip_lost","Payload":"{\"Session\":\"0c69c61453a96765\"}"}
```

- `Session` is the tag (10.2) of the IP link the sender closed.
- **Sender.** When a device closes an IP link to a `ble-standby` peer that also has a BLE link open (standby or about to be promoted), it sends one `ip_lost` naming that IP link on the BLE link. It does not send one when the IP link ended because:
  - the peer sent CLOSE, or unpaired or blocked;
  - a newer IP link to that peer took over;
  - this device is stopping.
  It goes over BLE only, and only to cap peers. A device that can't tell the peer's clean close from a socket error (HarmonyOS) sends it in those cases too; the peer has no IP link with that tag any more, so it ignores it.
- **Receiver.** It accepts `ip_lost` on any link from that peer. If its IP link to the sender (the map entry, or any other open IP link to that sender) has exactly this tag, it closes that link, which promotes the standby (10.4). It does not send `ip_lost` back. A tag that is not 16 lowercase hex characters, or matches no open IP link, is ignored; so is a payload that doesn't parse.
- Replay is harmless: lines are sealed per session, and a tag names one IP session, so a late `ip_lost` can't close a newer IP link.
- JSON: receivers parse the envelope and payload and compare values. Escaping may differ by platform (Windows may write `\u0022` for `"`); the vector line is the plain form.

### 10.4 Parking and promotion

Per peer, a device has at most one link in the map (the one that carries traffic) and at most one standby link. A peer has at most one BLE link across both; a newer proven BLE link replaces the older one.

- **Park.** A BLE link proven while an IP link to the same cap peer is open, or a BLE link replaced in the map by a newer IP link, becomes the standby. It stays open with no timer.
- **On a parked link** each side sends only:
  - heartbeat pings;
  - dual-sent `entry` and `delete` lines (10.5);
  - `ip_lost`.
  It sends no `history_head`, `history_batch`, `history_request`, file offers or asks, `ble_key` or `ble_key_ack` there. Each side still reads everything that arrives on it and handles `entry`, `delete`, `unpair` and `ip_lost`.
- **The sides can disagree for a moment.** One side may have promoted, or have no IP link, while the other still holds the link parked. So a `history_head` that arrives on a parked link is kept (the newest one wins) and handled as soon as that link is promoted; it is dropped if the link closes first. Anything else not listed above is dropped.
- **Parking a link that carried traffic** ends what was in flight on it, as if it had closed: unfinished incoming files and unanswered `history_request`s are asked again over the map link, and outgoing file streams on it stop (the peer asks again over the map link).
- **Promote.** When the map's IP link to that peer closes, for any reason, the standby moves into the map. The promoting side then sends `history_head` on it, as on any new link, and the peer asks for what it lacks under the normal link policy. The side that detected the loss also sends `ip_lost` (10.3). Files come back later over IP, as today.
- **Delta head on promotion.** The promoting side's `history_head` may be a delta. It is one when the last head this device sent that peer went on a link that stayed open at least the head settle time (10.6) after it was sent. The delta lists only the tombstones recorded since that head was made, and at most the newest 20 keys (with their `Times`). Otherwise, or after a restart or an unpair, the full head goes. The parked link already carried the live entries and deletes, and the last head carried the newest 500 tombstones as they were then, so a delta still covers every tombstone a full head would. Receivers are unchanged: `Keys` and `Deleted` are "at most" lists (docs/protocol.md), and nothing is inferred from a key or tombstone being absent. A key left out is offered again by the next IP link's head.
- **Lanes.** On a BLE link `history_head` goes on the history lane with the `history_batch` answers, so a live line queued after it is written first. The `history_batch` answers on BLE hold text only, up to 4 KiB (the newest text always, whatever its size).
- **IP back.** A new IP link is proven as today and takes the map; the BLE link goes back to the standby, still open. The `history_head` for the new link goes over IP.

### 10.5 Dual-send

While a peer has a standby link:
- every live `entry` whose sealed line is at most 4096 bytes, and every `delete`, is also sent on the standby;
- "sealed line" is the Base64 AES-GCM line as written to the stream, without its `\n`; so 4096 is sent twice and 4097 only on the map link;
- this is the sender's choice; a receiver handles a line of any size on any link.

**Receiver order rule.** The same entry may arrive on both links, and a big IP-only entry may land after a newer dual-sent one. A live entry from peer P is applied to the clipboard only if its `Timestamp` is at least the newest `Timestamp` applied from P since this app started; otherwise it goes into history only. A key already in history is not applied again. Timestamps are compared only within one sender's clock.

The rule applies only to entries that came on a link whose handshake named `ble-standby` on both sides (10.1), and only to entries with no `Batch`. A batch's members keep the group rules of docs/protocol.md; with any other peer the old rules hold. The rule applies only to entries that come on a link where both sides named the cap, and only to entries with no `Batch`; any other entry is applied as before.

### 10.6 Timers both sides use

| What | Value |
|---|---|
| Heartbeat ping (sealed `__ping__`), every link to a cap peer | 3000 ms |
| IP looks dead: IP link silent for at least this, while the standby heard something less than this ago | 6500 ms, checked every 1000 ms |
| Standby link, cap peer | no timer |
| Drain, peer without the cap | 30 s settled, 60 s at most (unchanged) |
| Watchdogs | unchanged (Windows 15 s, HarmonyOS 9 s) |
| Ident | 5 s per step on the central; 5 s in all on the peripheral (section 5) |
| Dual-send limit | sealed line ≤ 4096 bytes; `delete` always |
| Head settle (delta head on promotion, 10.4) | 24 s (longer than the slowest watchdog close: Windows' 15 s on a 3 s tick, up to 21 s) |
| Delta head keys | at most 20 |

"Silent" means no bytes read on that link, pings included. When the IP-looks-dead rule fires, the side that saw it closes the IP link and sends `ip_lost` (10.3).
