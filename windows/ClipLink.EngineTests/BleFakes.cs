using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using ClipLink.Tests;

namespace ClipLink.EngineTests;

// The fake radio and phone the BLE engine tests share.
internal static class BleFakes
{
    public static readonly byte[] CentralKey = Enumerable.Range(0x20, 32).Select(b => (byte)b).ToArray();
    public static readonly byte[] PhoneKey = Enumerable.Range(0x00, 32).Select(b => (byte)b).ToArray();
    public static readonly byte[] StrangerKey = Enumerable.Range(0x60, 32).Select(b => (byte)b).ToArray();
    public const ulong PhoneAddress = 0xC0FFEE000001;
}

internal sealed class FakeCentral : IBleCentral
{
    private int connects;
    public volatile bool Scanning;
    public Func<MemoryPacketLink>? Next;
    public MemoryPacketLink? Last;

    public event Action<BleAdvert>? AdvertSeen;

    public int Connects => Volatile.Read(ref connects);

    public void StartScan() => Scanning = true;

    public void StopScan() => Scanning = false;

    public void Advertise(byte[]? token, ulong address = BleFakes.PhoneAddress) =>
        AdvertSeen?.Invoke(new BleAdvert(address, BleAddressType.Random, token, DateTime.UtcNow));

    public Task<IBlePacketLink> ConnectAsync(BleAdvert advert, CancellationToken cancellationToken)
    {
        Interlocked.Increment(ref connects);
        Last = Next!();
        return Task.FromResult<IBlePacketLink>(Last);
    }
}

internal sealed class FixedKeys(string peer) : IBleKeys
{
    public byte[]? KeyInUse => BleFakes.CentralKey;

    public IReadOnlyList<byte[]> KeysOf(string peerId) => peerId == peer ? [BleFakes.PhoneKey] : [];
}

// The phone's side of a BLE link, as a peripheral: Ident signed with
// signKey and checking C2 against centralKey (BleFakes.CentralKey when not
// given), then the handshake as the acceptor, then it listens.
internal sealed class Phone : IDisposable
{
    private readonly string label = TestData.NewLabel("blephone");
    private readonly DeviceIdentity identity;
    private readonly List<string> types = new();

    public Phone(RawPeer device) => identity = device.Identity;

    public BleStream? Stream { get; private set; }

    public MemoryPacketLink Accept(string nodeId, byte[] signKey, byte[]? centralKey = null)
    {
        var (central, peripheral) = MemoryPacketLink.Pair();
        var stream = new BleStream(peripheral);
        Stream = stream;
        _ = Task.Run(async () =>
        {
            try
            {
                if (!await IdentAsync(stream, signKey, centralKey ?? BleFakes.CentralKey)) return;
                var trust = new TrustStore(label);
                trust.Trust(nodeId);
                var conn = await PeerConnection.CreateAsync(new BleLinkTransport(stream), identity, trust, new PassphraseKeyStore(label), "ble phone");
                if (conn == null) return;
                conn.MessageReceived += text =>
                {
                    lock (types) types.Add(JsonSerializer.Deserialize<Envelope>(text)!.Type);
                };
                _ = conn.Listen();
            }
            catch (Exception)
            {
                // the central closed it
            }
        });
        return central;
    }

    public bool Got(string type)
    {
        lock (types) return types.Contains(type);
    }

    private static async Task<bool> IdentAsync(Stream stream, byte[] signKey, byte[] centralKey)
    {
        byte[] c1 = new byte[BleIdent.C1Length];
        await stream.ReadExactlyAsync(c1);
        byte[] nc = BleIdent.ReadC1(c1)!;
        byte[] np = BleIdent.NewNonce();
        await stream.WriteAsync(BleIdent.P1(signKey, nc, np));
        byte[] c2 = new byte[BleIdent.C2Length];
        await stream.ReadExactlyAsync(c2);
        if (BleIdent.MatchC2(c2, nc, np, [centralKey]) != 0) return false;
        await stream.WriteAsync(BleIdent.P2());
        return true;
    }

    public void Dispose() => TestData.Delete(label);
}

