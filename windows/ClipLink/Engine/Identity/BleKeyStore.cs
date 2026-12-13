using System.Security.Cryptography;
using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Storage;

namespace ClipboardDaemon.Identity;

// The BLE keys on disk (docs/ble-wire.md, section 3): the BleKeyRing's state
// as JSON, DPAPI-encrypted for this Windows user like the identity key,
// written whole through SafeFile. A file that can't be read starts a fresh
// ring: a new key at Gen 1, which peers take (they don't compare Gens), and
// the peers' keys come again at their next session.
public sealed class BleKeyStore : IBleKeys
{
    private readonly object gate = new();
    private readonly string path;
    private readonly BleKeyRing ring;

    public BleKeyStore(string label, Func<DateTime>? now = null)
    {
        string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ClipboardDaemon");
        Directory.CreateDirectory(dir);
        path = Path.Combine(dir, $"blekeys{label}.bin");
        var state = SafeFile.ReadStream(path, Load, "the BLE keys");
        ring = new BleKeyRing(state, now);
        if (ring.EnsureOwn()) Save();
    }

    public byte[]? KeyInUse
    {
        get { lock (gate) return ring.OwnInUse(); }
    }

    public IReadOnlyList<byte[]> KeysOf(string peerId)
    {
        lock (gate) return ring.KeysOf(peerId);
    }

    // This PC's newest key and its Gen.
    public (byte[] Key, uint Gen) Newest
    {
        get
        {
            lock (gate)
            {
                var newest = ring.Newest!;
                return (newest.Key, newest.Gen);
            }
        }
    }

    public bool NeedsSend(string peerId)
    {
        lock (gate) return ring.NeedsSend(peerId);
    }

    // The newest of this PC's Gens the peer acked; 0 for none.
    public uint AckedGenOf(string peerId)
    {
        lock (gate) return ring.Data.Peers.FirstOrDefault(peer => peer.DeviceId == peerId)?.AckedGen ?? 0;
    }

    public void NoteCap(string peerId, bool hasCap) => Change(r => r.NoteCap(peerId, hasCap));

    public void Accept(string peerId, byte[] key, uint gen) => Change(r => r.Accept(peerId, key, gen));

    public void Acked(string peerId, uint gen) => Change(r => r.Acked(peerId, gen));

    // A peer was removed or blocked: its keys go, and this PC makes a new one.
    public void PeerRemoved(string peerId) => Change(r =>
    {
        r.Forget(peerId);
        r.Rotate();
        return true;
    });

    private void Change(Func<BleKeyRing, bool> change)
    {
        lock (gate)
        {
            if (change(ring)) Save();
        }
    }

    // (Inside the lock, or before the store is shared.) A failed write keeps
    // the change for this run.
    private void Save()
    {
        try
        {
            byte[] plain = JsonSerializer.SerializeToUtf8Bytes(ring.Data);
            byte[] sealedBytes = ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
            SafeFile.Write(path, stream => stream.Write(sealedBytes));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or CryptographicException)
        {
            Console.WriteLine($"[ble] couldn't save the BLE keys: {ex.Message}");
        }
    }

    // A blob DPAPI can't open counts as unreadable JSON: SafeFile then keeps
    // it aside and tries the backup.
    private static BleKeyRing.State Load(Stream stream)
    {
        using var buffer = new MemoryStream();
        stream.CopyTo(buffer);
        byte[] plain;
        try
        {
            plain = ProtectedData.Unprotect(buffer.ToArray(), null, DataProtectionScope.CurrentUser);
        }
        catch (CryptographicException ex)
        {
            throw new JsonException("the BLE keys file doesn't decrypt", ex);
        }
        var state = JsonSerializer.Deserialize<BleKeyRing.State>(plain) ?? throw new JsonException("no BLE keys in the file");
        state.Self.RemoveAll(key => key.Key.Length != BleKeyRing.KeyLength || key.Gen == 0);
        state.Peers.RemoveAll(peer => string.IsNullOrEmpty(peer.DeviceId));
        return state;
    }
}
