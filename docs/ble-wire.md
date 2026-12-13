# BLE wire format

Every byte the Bluetooth LE fallback puts on air, so that all apps match. The design and the reasons behind it are in [ble-fallback-design.md](ble-fallback-design.md). The test vectors are in [ble-vectors.json](ble-vectors.json), made by [tools/ble_vectors.py](tools/ble_vectors.py) (`python docs/tools/ble_vectors.py` from the repo root). Every app's tests check its code against that file.

Points the design left open are marked **decided in spec**.

Conventions: hex is lowercase. `‖` joins byte strings. `[a..b]` is bytes a up to, not including, b. Text labels are ASCII with no terminator. HMAC is HMAC-SHA256.

## 1. UUIDs

| Name | UUID | Properties | Permissions |
|---|---|---|---|
| Service | `81060000-e6c4-4609-9a54-2464ab7bfe69` | primary | |
| Rx, central to peripheral | `81060002-e6c4-4609-9a54-2464ab7bfe69` | Write Without Response (0x04) only | open |
| Tx, peripheral to central | `81060003-e6c4-4609-9a54-2464ab7bfe69` | Notify (0x10) only | open |
| Tx CCCD | `00002902-0000-1000-8000-00805f9b34fb` | | open (read and write) |

- The base was drawn at random once (**decided in spec**, replacing the design's placeholder). The service, Rx and Tx differ only in bytes 2 and 3.
- No attribute needs encryption, authentication, MITM or signing. Nothing ever calls `createBond` or pairs.
- Rx has no Read and no Write With Response. Tx has no Read and no Indicate.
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
| Windows | `GattSession.MaxPduSize − 3` |
| Android, HarmonyOS | negotiated ATT MTU − 5 |
| iOS | `maximumWriteValueLength(.withoutResponse)` or `CBCentral.maximumUpdateValueLength` |
| Before the MTU exchange ends | 20 |

The sender reads V again before each packet.

**Sequence.** Each direction of each connection has its own DATA counter. It starts at 0 with the first Ident byte and goes up by 1 per DATA packet, mod 64. CLOSE and reserved packets don't count.

**Sender (decided in spec).**
- Never sends an empty DATA packet.
- Cuts the outgoing bytes into packets of `max` bytes. Packet edges don't have to line up with Ident messages or lines. A sender may send a short packet at the end of a message or line, or pack the next one in. Receivers never rely on edges.
- Sends a CLOSE header with sequence bits 0.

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

## 8. ClipLink lines on the stream

- After P2 the stream carries exactly what TCP carries: UTF-8 lines ended by `\n` (readers accept `\r\n`). First the plain handshake JSON lines, then the Base64 AES-GCM lines, heartbeats included.
- The central is the dialer and the peripheral the acceptor. So the peripheral writes its handshake line first, right after P2, as on TCP.
- Lines and packets are independent. A line takes as many DATA packets as it needs, and a packet may hold the end of one line and the start of the next.
- Example, vector `line_v20`: the 43-byte line `{"EphemeralPublicKey":"AAAA","Protocol":2}\n` at V = 20 (and sequence starting at 0) gives three packets: `007b22457068656d6572616c5075626c69634b65`, `0179223a2241414141222c2250726f746f636f6c` and `02223a327d0a`. In a real connection, Ident bytes come first and take sequence numbers 0 and up.
- What may go on a BLE link (text, images under the cap, no files) is decided above this layer. See the design's section 5.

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

In a reorder case the receiver checks the gap timer at each step's `t_ms` before handling the packet, and again at `tick_ms` if it is not null. After a close it ignores later packets.
