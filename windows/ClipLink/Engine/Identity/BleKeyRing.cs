using System.Security.Cryptography;

namespace ClipboardDaemon.Identity;

// This PC's BLE keys and its peers' (docs/ble-wire.md, section 3), as plain
// state that BleKeyStore keeps. The rules:
// - this PC's newest key is in use once every peer whose last handshake
//   named "ble" has acked it, or 7 days after it was made; until then the one
//   before it;
// - a peer's key that differs from the one held becomes current, and the old
//   one is still tried for 8 days;
// - a peer is sent the newest key at each proven session until it acks it.
// Not thread-safe: BleKeyStore locks around it.
public sealed class BleKeyRing
{
    public static readonly TimeSpan SwitchAfter = TimeSpan.FromDays(7);
    public static readonly TimeSpan PreviousKept = TimeSpan.FromDays(8);
    public const int KeyLength = 32;

    public sealed class SelfKey
    {
        public byte[] Key { get; set; } = Array.Empty<byte>();
        public uint Gen { get; set; }
        public DateTime MadeAt { get; set; }
    }

    public sealed class PeerRecord
    {
        public string DeviceId { get; set; } = "";
        public byte[]? Current { get; set; }
        public uint CurrentGen { get; set; }
        public byte[]? Previous { get; set; }
        public DateTime ReplacedAt { get; set; }
        // The newest of this PC's Gens the peer acked; 0 for none.
        public uint AckedGen { get; set; }
        // Its last handshake named "ble".
        public bool HasCap { get; set; }
    }

    public sealed class State
    {
        // Oldest first; at most the newest two.
        public List<SelfKey> Self { get; set; } = new();
        public List<PeerRecord> Peers { get; set; } = new();
    }

    private readonly Func<DateTime> now;

    public BleKeyRing(State? state = null, Func<DateTime>? now = null)
    {
        Data = state ?? new State();
        this.now = now ?? (() => DateTime.UtcNow);
    }

    public State Data { get; }

    public SelfKey? Newest => Data.Self.Count > 0 ? Data.Self[^1] : null;

    // Makes the first key if there is none. True when something changed.
    public bool EnsureOwn()
    {
        if (Newest != null) return false;
        Data.Self.Add(NewKey(1));
        return true;
    }

    // A new key at Gen + 1, kept beside the one before it.
    public void Rotate()
    {
        uint gen = Newest?.Gen ?? 0;
        Data.Self.Add(NewKey(gen == uint.MaxValue ? 1 : gen + 1));
        if (Data.Self.Count > 2) Data.Self.RemoveRange(0, Data.Self.Count - 2);
    }

    // The key this PC signs Ident with.
    public byte[]? OwnInUse()
    {
        if (Newest is not { } newest) return null;
        if (Data.Self.Count < 2 || now() - newest.MadeAt >= SwitchAfter) return newest.Key;
        bool allAcked = Data.Peers.All(peer => !peer.HasCap || peer.AckedGen == newest.Gen);
        return allAcked ? newest.Key : Data.Self[^2].Key;
    }

    // The peer's keys, current then previous while kept; none until both
    // sides hold each other's (it acked one of this PC's keys), since Ident
    // needs both.
    public IReadOnlyList<byte[]> KeysOf(string deviceId)
    {
        if (Peer(deviceId) is not { Current: { } current, AckedGen: > 0 } peer) return Array.Empty<byte[]>();
        if (peer.Previous is { } previous && now() - peer.ReplacedAt < PreviousKept) return new[] { current, previous };
        return new[] { current };
    }

    // A valid ble_key from the peer. True when the state changed.
    public bool Accept(string deviceId, byte[] key, uint gen)
    {
        var peer = PeerOrNew(deviceId);
        if (peer.CurrentGen == gen && peer.Current is { } held && held.AsSpan().SequenceEqual(key)) return false;
        if (peer.Current != null)
        {
            peer.Previous = peer.Current;
            peer.ReplacedAt = now();
        }
        peer.Current = key.ToArray();
        peer.CurrentGen = gen;
        return true;
    }

    public bool Acked(string deviceId, uint gen)
    {
        var peer = PeerOrNew(deviceId);
        if (peer.AckedGen == gen) return false;
        peer.AckedGen = gen;
        return true;
    }

    public bool NoteCap(string deviceId, bool hasCap)
    {
        var peer = PeerOrNew(deviceId);
        if (peer.HasCap == hasCap) return false;
        peer.HasCap = hasCap;
        return true;
    }

    public bool NeedsSend(string deviceId) =>
        Newest is { } newest && (Peer(deviceId)?.AckedGen ?? 0) != newest.Gen;

    public bool Forget(string deviceId) => Data.Peers.RemoveAll(peer => peer.DeviceId == deviceId) > 0;

    private PeerRecord? Peer(string deviceId) => Data.Peers.FirstOrDefault(peer => peer.DeviceId == deviceId);

    private PeerRecord PeerOrNew(string deviceId)
    {
        if (Peer(deviceId) is { } known) return known;
        var record = new PeerRecord { DeviceId = deviceId };
        Data.Peers.Add(record);
        return record;
    }

    private SelfKey NewKey(uint gen) => new() { Key = RandomNumberGenerator.GetBytes(KeyLength), Gen = gen, MadeAt = now() };
}
