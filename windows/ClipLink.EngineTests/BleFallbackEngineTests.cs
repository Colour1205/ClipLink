using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// The engine's BLE fallback with a fake radio: a trusted device with no IP
// link is found by its advert token, dialled, identified and linked over an
// in-memory GATT link with the ordinary handshake; Ident with the wrong key
// links nothing; an IP link replaces the BLE one, which drains and comes back
// when IP goes.
public class BleFallbackEngineTests
{
    private static readonly byte[] CentralKey = Enumerable.Range(0x20, 32).Select(b => (byte)b).ToArray();
    private static readonly byte[] PhoneKey = Enumerable.Range(0x00, 32).Select(b => (byte)b).ToArray();
    private static readonly byte[] StrangerKey = Enumerable.Range(0x60, 32).Select(b => (byte)b).ToArray();
    private const ulong PhoneAddress = 0xC0FFEE000001;

    private sealed class FakeCentral : IBleCentral
    {
        private int connects;
        public volatile bool Scanning;
        public Func<MemoryPacketLink>? Next;
        public MemoryPacketLink? Last;

        public event Action<BleAdvert>? AdvertSeen;

        public int Connects => Volatile.Read(ref connects);

        public void StartScan() => Scanning = true;

        public void StopScan() => Scanning = false;

        public void Advertise(byte[]? token) =>
            AdvertSeen?.Invoke(new BleAdvert(PhoneAddress, BleAddressType.Random, token, DateTime.UtcNow));

        public Task<IBlePacketLink> ConnectAsync(BleAdvert advert, CancellationToken cancellationToken)
        {
            Interlocked.Increment(ref connects);
            Last = Next!();
            return Task.FromResult<IBlePacketLink>(Last);
        }
    }

    private sealed class FixedKeys(string peer) : IBleKeys
    {
        public byte[]? KeyInUse => CentralKey;

        public IReadOnlyList<byte[]> KeysOf(string peerId) => peerId == peer ? [PhoneKey] : [];
    }

    // The phone's side of a BLE link, as a peripheral: Ident signed with
    // signKey, then the handshake as the acceptor, then it listens.
    private sealed class Phone : IDisposable
    {
        private readonly string label = TestData.NewLabel("blephone");
        private readonly DeviceIdentity identity;
        private readonly List<string> types = new();

        public Phone(RawPeer device) => identity = device.Identity;

        public BleStream? Stream { get; private set; }

        public MemoryPacketLink Accept(string nodeId, byte[] signKey)
        {
            var (central, peripheral) = MemoryPacketLink.Pair();
            var stream = new BleStream(peripheral);
            Stream = stream;
            _ = Task.Run(async () =>
            {
                try
                {
                    if (!await IdentAsync(stream, signKey)) return;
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

        private static async Task<bool> IdentAsync(Stream stream, byte[] signKey)
        {
            byte[] c1 = new byte[BleIdent.C1Length];
            await stream.ReadExactlyAsync(c1);
            byte[] nc = BleIdent.ReadC1(c1)!;
            byte[] np = BleIdent.NewNonce();
            await stream.WriteAsync(BleIdent.P1(signKey, nc, np));
            byte[] c2 = new byte[BleIdent.C2Length];
            await stream.ReadExactlyAsync(c2);
            if (BleIdent.MatchC2(c2, nc, np, [CentralKey]) != 0) return false;
            await stream.WriteAsync(BleIdent.P2());
            return true;
        }

        public void Dispose() => TestData.Delete(label);
    }

    private static (TestNode Node, RawPeer Device, Phone Phone, FakeCentral Central) Setup()
    {
        var node = new TestNode("blea");
        var device = new RawPeer("bleb");
        var central = new FakeCentral();
        node.Start(more: options => options with
        {
            BleCentral = central,
            BleKeys = new FixedKeys(device.Id),
            BleFallbackWait = TimeSpan.FromMilliseconds(300),
        });
        node.Trust(device.Id);
        return (node, device, new Phone(device), central);
    }

    private static DeviceListing? Row(TestNode node, string id) => node.Engine!.GetDevices().FirstOrDefault(row => row.PublicKey == id);

    private static async Task LinkOverBle(TestNode node, RawPeer device, Phone phone, FakeCentral central)
    {
        Assert.True(await Wait.Until(() => central.Scanning));
        central.Next = () => phone.Accept(node.Id, PhoneKey);
        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: true }));
    }

    [Fact]
    public async Task A_trusted_device_without_ip_is_linked_over_ble()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        await LinkOverBle(node, device, phone, central);

        Assert.True(central.Last!.IsIdentified);
        Assert.Null(Row(node, device.Id)!.ConnectedAddress);
        Assert.True(await Wait.Until(() => phone.Got("history_head")));
    }

    [Fact]
    public async Task Ident_with_an_unknown_key_links_nothing_and_the_address_rests()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => central.Scanning));
        central.Next = () => phone.Accept(node.Id, StrangerKey);

        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));

        Assert.True(await Wait.Until(() => central.Last?.Written.LastOrDefault() is [0x80, (byte)CloseReason.Ident]));
        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));
        await Wait.Quiet();
        Assert.Equal(1, central.Connects);
        Assert.False(Row(node, device.Id)!.Connected);
    }

    [Fact]
    public async Task An_advert_with_someone_elses_token_isnt_dialled()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => central.Scanning));

        central.Advertise(AdvertToken.Make(StrangerKey, AdvertToken.NewSalt()));
        await Wait.Quiet();

        Assert.Equal(0, central.Connects);
    }

    [Fact]
    public async Task A_device_on_ip_is_no_ble_candidate()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await device.ConnectAsync(node);
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { } row && (row.Connected || row.Waiting)));
        await Task.Delay(1500); // past the fallback wait and a loop tick

        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));
        await Wait.Quiet();

        Assert.Equal(0, central.Connects);
        Assert.False(central.Scanning);
    }

    [Fact]
    public async Task Ip_replaces_ble_which_drains_and_takes_over_again_when_ip_goes()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await LinkOverBle(node, device, phone, central);

        await device.ConnectAsync(node);
        await device.SendHeadAsync([]); // proves the IP session
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: false, ConnectedAddress: "127.0.0.1" }));
        Assert.False(phone.Stream!.HasEnded); // draining, not closed

        device.Close();
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: true }));
        Assert.Equal(1, central.Connects); // no new BLE link
    }

    [Fact]
    public async Task Switched_off_it_doesnt_scan_and_its_ble_link_closes()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await LinkOverBle(node, device, phone, central);

        node.Engine!.SetBluetooth(false);

        Assert.True(await Wait.Until(() => phone.Stream!.HasEnded));
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: false }));
        await Task.Delay(1500); // past the fallback wait and a loop tick
        Assert.False(central.Scanning);
        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));
        await Wait.Quiet();
        Assert.Equal(1, central.Connects);

        node.Engine.SetBluetooth(true);
        Assert.True(await Wait.Until(() => central.Scanning));
    }

    [Fact]
    public async Task Started_switched_off_it_never_scans()
    {
        var node = new TestNode("bleoff");
        var device = new RawPeer("bleoffb");
        using var _node = node;
        using var _device = device;
        var central = new FakeCentral();
        node.Start(more: options => options with
        {
            BleCentral = central,
            BleKeys = new FixedKeys(device.Id),
            BleFallbackWait = TimeSpan.FromMilliseconds(300),
            Bluetooth = false,
        });
        node.Trust(device.Id);

        await Task.Delay(1500); // past the fallback wait and a loop tick

        Assert.False(node.Engine!.BluetoothOn);
        Assert.False(central.Scanning);
    }
}
