"""Reference model of the ClipLink BLE wire format (docs/ble-wire.md).

Writes docs/ble-vectors.json. Run from the repo root:
    python docs/tools/ble_vectors.py
The output is deterministic: every key, salt and nonce is fixed below.
"""
import base64
import hashlib
import hmac
import json
import sys
import uuid
from pathlib import Path

SERVICE = uuid.UUID("81060000-e6c4-4609-9a54-2464ab7bfe69")
RX = uuid.UUID("81060002-e6c4-4609-9a54-2464ab7bfe69")
TX = uuid.UUID("81060003-e6c4-4609-9a54-2464ab7bfe69")
CCCD_16 = 0x2902

T_DATA, T_CREDIT, T_CLOSE, T_RESERVED = 0, 1, 2, 3
SEQ_MOD = 64
WINDOW = 8
GAP_MS = 2000
MAX_SEGMENT_VALUE = 512

CLOSE_NORMAL, CLOSE_GAP, CLOSE_WINDOW, CLOSE_OVERFLOW, CLOSE_IDENT, CLOSE_PROTOCOL = range(6)


def h(b: bytes) -> str:
    return b.hex()


def mac(key: bytes, label: bytes, *parts: bytes) -> bytes:
    return hmac.new(key, label + b"".join(parts), hashlib.sha256).digest()


def le(u: uuid.UUID) -> bytes:
    return u.bytes[::-1]


# ---- advert -------------------------------------------------------------

def token(key: bytes, salt: bytes) -> bytes:
    assert len(salt) == 3
    return salt + mac(key, b"CLB1-adv", salt)[:3]


def token_matches(key: bytes, tok: bytes) -> bool:
    return len(tok) == 6 and hmac.compare_digest(token(key, tok[:3]), tok)


def primary_advert() -> bytes:
    flags = bytes([0x02, 0x01, 0x06])
    uuids = bytes([0x11, 0x07]) + le(SERVICE)
    return flags + uuids


def scan_response(tok: bytes) -> bytes:
    body = bytes([0x21]) + le(SERVICE) + tok
    return bytes([len(body)]) + body


# ---- ident --------------------------------------------------------------

def c1(nc): return b"\x01" + nc
def p1(kp, nc, np_): return b"\x02" + np_ + mac(kp, b"CLB1-p", nc, np_)[:16]
def c2(kc, nc, np_): return b"\x03" + mac(kc, b"CLB1-c", np_, nc)[:16]
def p2(): return b"\x04"


# ---- hot standby (section 10) -------------------------------------------

STANDBY_CAP = "ble-standby"
TAG_LABEL = b"CLB1-tag"
HEARTBEAT_MS = 3000
IP_SILENCE_MS = 6500
STANDBY_TICK_MS = 1000
DUAL_SEND_MAX_LINE = 4096


def session_tag(session_key: bytes) -> str:
    assert len(session_key) == 32
    return hashlib.sha256(TAG_LABEL + session_key).digest()[:8].hex()


def compact(obj) -> str:
    return json.dumps(obj, separators=(",", ":"))


def ip_lost_payload(tag: str) -> str:
    return compact({"Session": tag})


def ip_lost_line(tag: str) -> str:
    return compact({"Type": "ip_lost", "Payload": ip_lost_payload(tag)})


def standby(k_a: bytes, k_b: bytes):
    tag = session_tag(k_a)
    assert tag == "0c69c61453a96765"
    other = session_tag(k_b)
    assert other != tag
    return {
        "cap": STANDBY_CAP,
        "session_key": h(k_a),
        "tag_prefix": h(TAG_LABEL),
        "tag_input": h(TAG_LABEL + k_a),
        "tag": tag,
        "other_session_key": h(k_b),
        "other_tag": other,
        "ip_lost_payload": ip_lost_payload(tag),
        "ip_lost_line": ip_lost_line(tag),
        "limits": {
            "heartbeat_ms": HEARTBEAT_MS,
            "ip_silence_ms": IP_SILENCE_MS,
            "standby_tick_ms": STANDBY_TICK_MS,
            "dual_send_max_line_bytes": DUAL_SEND_MAX_LINE,
        },
    }


# ---- segments -----------------------------------------------------------

def header(t, seq=0):
    return bytes([(t << 6) | (seq & 0x3F)])


def segment_payload_max(v: int) -> int:
    return min(v, MAX_SEGMENT_VALUE) - 1


def encode_data(data: bytes, v: int, first_seq: int):
    size = segment_payload_max(v)
    out, seq = [], first_seq
    for i in range(0, len(data), size):
        out.append(header(T_DATA, seq) + data[i:i + size])
        seq = (seq + 1) % SEQ_MOD
    return out, seq


def encode_close(reason: int) -> bytes:
    return header(T_CLOSE) + bytes([reason])


def decode(pkt: bytes):
    if not pkt:
        return {"kind": "invalid"}
    t, seq = pkt[0] >> 6, pkt[0] & 0x3F
    if t == T_DATA:
        return {"kind": "data", "seq": seq, "payload": h(pkt[1:])}
    if t == T_CLOSE:
        return {"kind": "close", "reason": pkt[1] if len(pkt) > 1 else CLOSE_NORMAL}
    return {"kind": "ignore"}


class Reorder:
    """Receiver side: next expected seq, up to WINDOW parked segments."""

    def __init__(self, next_seq=0):
        self.next = next_seq
        self.parked = {}
        self.gap_since = None
        self.out = bytearray()
        self.closed = None

    def push(self, pkt: bytes, now_ms: int):
        if self.closed is not None:
            return
        self.tick(now_ms)
        if self.closed is not None:
            return
        d = decode(pkt)
        if d["kind"] == "invalid":
            self.closed = CLOSE_PROTOCOL
            return
        if d["kind"] == "ignore":
            return
        if d["kind"] == "close":
            self.closed = ("peer", d["reason"])
            return
        seq, payload = d["seq"], bytes.fromhex(d["payload"])
        if not payload:
            self.closed = CLOSE_PROTOCOL
            return
        dist = (seq - self.next) % SEQ_MOD
        if dist == 0:
            self.out += payload
            self.next = (self.next + 1) % SEQ_MOD
            while self.next in self.parked:
                self.out += self.parked.pop(self.next)
                self.next = (self.next + 1) % SEQ_MOD
            self.gap_since = None if not self.parked else now_ms
        elif dist <= WINDOW and seq not in self.parked:
            self.parked[seq] = payload
            if self.gap_since is None:
                self.gap_since = now_ms
        else:
            self.closed = CLOSE_WINDOW

    def tick(self, now_ms: int):
        if self.closed is None and self.gap_since is not None and now_ms - self.gap_since > GAP_MS:
            self.closed = CLOSE_GAP

    def result(self):
        c = self.closed
        if isinstance(c, tuple):
            close = {"by": "peer", "reason": c[1]}
        elif c is not None:
            close = {"by": "self", "reason": c}
        else:
            close = None
        return {"delivered": h(bytes(self.out)), "next": self.next, "close": close}


def reorder_case(name, steps, end_ms=None, next_seq=0):
    r = Reorder(next_seq)
    for t, pkt in steps:
        r.push(pkt, t)
    if end_ms is not None:
        r.tick(end_ms)
    return {
        "name": name,
        "next": next_seq,
        "steps": [{"t_ms": t, "packet": h(p)} for t, p in steps],
        "tick_ms": end_ms,
        "expect": r.result(),
    }


def seg(seq, payload: bytes):
    return header(T_DATA, seq) + payload


# ---- build --------------------------------------------------------------

def build():
    k_a = bytes(range(0x00, 0x20))   # device A (peripheral in the ident vectors)
    k_b = bytes(range(0x20, 0x40))   # device B (central)
    k_x = bytes([0xEE]) * 32          # a key nobody trusts
    salt = bytes.fromhex("a1b2c3")
    nc = bytes(range(0x40, 0x50))
    np_ = bytes(range(0x50, 0x60))

    tok = token(k_a, salt)
    assert token_matches(k_a, tok) and not token_matches(k_b, tok)

    line = b'{"EphemeralPublicKey":"AAAA","Protocol":2}\n'
    segs20, nxt20 = encode_data(line, 20, 0)
    segs185, nxt185 = encode_data(line, 185, 0)
    wrap, nxtw = encode_data(bytes(range(40)), 20, 62)

    a, b, c = b"AAA", b"BBB", b"CCC"
    reorder = [
        reorder_case("in_order", [(0, seg(0, a)), (1, seg(1, b)), (2, seg(2, c))]),
        reorder_case("swap_then_fill", [(0, seg(1, b)), (5, seg(0, a)), (6, seg(2, c))]),
        reorder_case("wrap_63_to_0", [(0, seg(63, a)), (1, seg(0, b))], next_seq=63),
        reorder_case("park_at_window_edge", [(0, seg(8, b)), (1, seg(0, a))]),
        reorder_case("beyond_window_closes", [(0, seg(9, b))]),
        reorder_case("old_seq_closes", [(0, seg(0, a)), (1, seg(0, a))]),
        reorder_case("duplicate_parked_closes", [(0, seg(2, b)), (1, seg(2, b))]),
        reorder_case("gap_2000ms_still_open", [(0, seg(1, b))], end_ms=2000),
        reorder_case("gap_2001ms_closes", [(0, seg(1, b))], end_ms=2001),
        reorder_case("gap_timer_restarts_on_progress",
                     [(0, seg(1, b)), (1500, seg(3, c)), (1900, seg(0, a))], end_ms=3800),
        reorder_case("reserved_types_ignored",
                     [(0, bytes([0x40, 0x01])), (1, bytes([0xC5])), (2, seg(0, a))]),
        reorder_case("peer_close", [(0, seg(0, a)), (1, encode_close(CLOSE_GAP)), (2, seg(1, b))]),
        reorder_case("close_without_reason_is_normal", [(0, bytes([0x80]))]),
        reorder_case("empty_packet_is_protocol_error", [(0, b"")]),
        reorder_case("header_only_data_closes", [(0, seg(0, a)), (1, seg(1, b""))]),
    ]

    return {
        "comment": "Generated by docs/tools/ble_vectors.py. All byte strings are lowercase hex. See docs/ble-wire.md.",
        "uuids": {
            "service": str(SERVICE),
            "rx": str(RX),
            "tx": str(TX),
            "cccd": "00002902-0000-1000-8000-00805f9b34fb",
            "service_le_hex": h(le(SERVICE)),
        },
        "advert": {
            "key": h(k_a),
            "salt": h(salt),
            "hmac_input": h(b"CLB1-adv" + salt),
            "token": h(tok),
            "primary": h(primary_advert()),
            "scan_response": h(scan_response(tok)),
            "service_data_value": h(tok),
            "non_matching_key": h(k_b),
        },
        "ident": {
            "k_peripheral": h(k_a),
            "k_central": h(k_b),
            "k_stranger": h(k_x),
            "nc": h(nc),
            "np": h(np_),
            "c1": h(c1(nc)),
            "p1": h(p1(k_a, nc, np_)),
            "c2": h(c2(k_b, nc, np_)),
            "p2": h(p2()),
            "p1_with_stranger_key": h(p1(k_x, nc, np_)),
            "c2_with_stranger_key": h(c2(k_x, nc, np_)),
            "central_stream_bytes": h(c1(nc) + c2(k_b, nc, np_)),
            "peripheral_stream_bytes": h(p1(k_a, nc, np_) + p2()),
        },
        "ble_key": {
            "key": h(k_a),
            "envelope_payload": json.dumps({"Key": base64.b64encode(k_a).decode(), "Gen": 1}, separators=(",", ":")),
            "ack_payload": json.dumps({"Gen": 1}, separators=(",", ":")),
        },
        "segments": {
            "segment_payload_max": {str(v): segment_payload_max(v) for v in (20, 23, 182, 185, 247, 512, 513)},
            "encode": [
                {"name": "line_v20", "v": 20, "first_seq": 0, "data": h(line),
                 "packets": [h(p) for p in segs20], "next_seq": nxt20},
                {"name": "line_v185", "v": 185, "first_seq": 0, "data": h(line),
                 "packets": [h(p) for p in segs185], "next_seq": nxt185},
                {"name": "wrap_from_62", "v": 20, "first_seq": 62, "data": h(bytes(range(40))),
                 "packets": [h(p) for p in wrap], "next_seq": nxtw},
            ],
            "close": {str(r): h(encode_close(r)) for r in range(6)},
            "decode": [
                {"packet": p, **decode(bytes.fromhex(p))}
                for p in ["0041", "3f42", "8003", "80", "4000", "c0", "8a01"]
            ],
            "reorder": reorder,
        },
        "standby": standby(k_a, k_b),
    }


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("docs/ble-vectors.json")
    out.write_text(json.dumps(build(), indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
