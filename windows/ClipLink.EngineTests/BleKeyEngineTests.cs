using ClipboardDaemon.Ble;
using ClipboardDaemon.Networking;
using Xunit;
using static ClipLink.EngineTests.BleFallbackEngineTests;

namespace ClipLink.EngineTests;

// The BLE key exchange (docs/ble-wire.md, section 3) in the real engine, with
// its own key store, against a scripted peer that speaks it the way the
// HarmonyOS app does: keys swapped over TCP, then a link over the fake BLE
// central with them.
public class BleKeyEngineTests
{
    private static readonly byte[] PhoneKey = BleFakes.PhoneKey;
    private static readonly IReadOnlyList<string> CapsWithoutBle =
        HandshakeMessage.CurrentCaps.Where(cap => cap != HandshakeMessage.BleCap).ToList();

    private static (TestNode Node, RawPeer Device, FakeCentral Central) Start(string name)
    {
        var node = new TestNode(name);
        var device = new RawPeer(name + "b");
        var central = new FakeCentral();
        node.Start(more: options => options with
        {
            BleCentral = central,
            BleFallbackWait = TimeSpan.FromMilliseconds(300),
        });
        node.Trust(device.Id);
        return (node, device, central);
    }

    // Connects over TCP, proves the session and takes the PC's key.
    private static async Task<BleKeyMessage.Key> ConnectForKey(TestNode node, RawPeer device, int count = 1)
    {
        await device.ConnectAsync(node);
        await device.SendHeadAsync([]);
        var sent = await device.WaitForAsync(BleKeyMessage.KeyType, count);
        Assert.True(sent.Count >= count);
        return BleKeyMessage.ParseKey(sent[count - 1].Payload)!;
    }

    [Fact]
    public async Task Keys_swapped_over_tcp_let_the_pc_link_over_ble()
    {
        var (node, device, central) = Start("blekey");
        using var _node = node;
        using var _device = device;
        using var phone = new Phone(device);

        var pcKey = await ConnectForKey(node, device);
        Assert.Equal(1u, pcKey.Gen);
        await device.SendAsync(BleKeyMessage.KeyType, BleKeyMessage.SerializeKey(PhoneKey, 7));
        var ack = (await device.WaitForAsync(BleKeyMessage.AckType, 1)).First();
        Assert.Equal(7u, BleKeyMessage.ParseAck(ack.Payload));
        await device.SendAsync(BleKeyMessage.AckType, BleKeyMessage.SerializeAck(pcKey.Gen));
        device.Close();

        Assert.True(await Wait.Until(() => central.Scanning));
        central.Next = () => phone.Accept(node.Id, PhoneKey, pcKey.Bytes);
        central.Advertise(AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()));
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: true }));
    }

    [Fact]
    public async Task A_repeat_of_the_current_key_is_acked_again()
    {
        var (node, device, _) = Start("blerep");
        using var _node = node;
        using var _device = device;
        await ConnectForKey(node, device);

        await device.SendAsync(BleKeyMessage.KeyType, BleKeyMessage.SerializeKey(PhoneKey, 1));
        await device.SendAsync(BleKeyMessage.KeyType, BleKeyMessage.SerializeKey(PhoneKey, 1));

        Assert.Equal(2, (await device.WaitForAsync(BleKeyMessage.AckType, 2)).Count);
    }

    [Fact]
    public async Task Without_an_ack_the_key_isnt_a_candidates_so_nothing_scans()
    {
        var (node, device, central) = Start("blenoack");
        using var _node = node;
        using var _device = device;
        await ConnectForKey(node, device);
        await device.SendAsync(BleKeyMessage.KeyType, BleKeyMessage.SerializeKey(PhoneKey, 1));
        await device.WaitForAsync(BleKeyMessage.AckType, 1);
        device.Close();

        await Task.Delay(1500); // past the fallback wait and a loop tick
        Assert.False(central.Scanning);
    }

    [Fact]
    public async Task A_peer_that_doesnt_name_ble_gets_no_key()
    {
        var (node, device, _) = Start("blenocap");
        using var _node = node;
        using var _device = device;

        await device.ConnectAsync(node, caps: CapsWithoutBle);
        await device.SendHeadAsync([]);
        await Wait.Quiet();

        Assert.Empty(device.Received(BleKeyMessage.KeyType));
    }

    [Fact]
    public async Task Removing_a_device_sends_the_rest_a_new_key()
    {
        var (node, device, _) = Start("blerot");
        using var _node = node;
        using var _device = device;
        using var other = new RawPeer("blerotc");
        node.Trust(other.Id);
        var first = await ConnectForKey(node, device);
        await device.SendAsync(BleKeyMessage.AckType, BleKeyMessage.SerializeAck(first.Gen));

        node.Engine!.UntrustDevice(other.Id);

        var next = BleKeyMessage.ParseKey((await device.WaitForAsync(BleKeyMessage.KeyType, 2))[1].Payload)!;
        Assert.Equal(2u, next.Gen);
        Assert.NotEqual(first.Bytes, next.Bytes);
    }
}
