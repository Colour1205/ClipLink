using System.Text.Json;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// The head a promoted standby sends (docs/ble-wire.md, section 10.4): a delta
// when the peer surely heard the last one, else the full head, which on BLE
// lists the newest 20 keys and 50 tombstones (section 8); and on BLE it
// waits behind live lines.
[Collection("engine log")]
public class BleStandbyHeadEngineTests
{
    private const int Seeded = HistoryHead.MaxDeleted;

    private static (TestNode Node, RawPeer Device, PhoneCentral Phone, FakePeripheral Peripheral) Setup(string name, TimeSpan settle)
    {
        var node = new TestNode(name + "a");
        var device = new RawPeer(name + "b");
        var peripheral = new FakePeripheral();
        node.SeedDeleted(Enumerable.Range(1, Seeded).Select(n => $"old-{n}").ToArray());
        node.SeedHistory(Enumerable.Range(1, 40).Select(n => node.Make($"item {n}", n)).ToArray());
        node.Start(more: options => options with
        {
            BlePeripheral = peripheral,
            BleKeys = new FixedKeys(device.Id),
            HeadSettle = settle,
        });
        node.Trust(device.Id);
        return (node, device, new PhoneCentral(device), peripheral);
    }

    private static bool OnIp(TestNode node, string id) =>
        BleFallbackEngineTests.Row(node, id) is { Connected: true, OverBluetooth: false };

    private static bool OnBle(TestNode node, string id) =>
        BleFallbackEngineTests.Row(node, id) is { Connected: true, OverBluetooth: true };

    private static async Task ConnectIpAndPark(TestNode node, RawPeer device, PhoneCentral phone, FakePeripheral peripheral)
    {
        await device.ConnectAsync(node);
        await device.SendHeadAsync([]);
        Assert.True(await Wait.Until(() => OnIp(node, device.Id)));
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => LogTap.Contains("standby parked")));
    }

    private static HistoryHead.SyncHead Head(Envelope envelope) => HistoryHead.ParseSync(envelope.Payload)!;

    private static async Task<HistoryHead.SyncHead> PromotedHead(PhoneCentral phone)
    {
        Assert.True(await Wait.Until(() => phone.Got("history_head")));
        return Head(phone.Received("history_head").Single());
    }

    [Fact]
    public async Task A_settled_standby_sends_only_the_newer_tombstones_and_20_keys()
    {
        var (node, device, phone, peripheral) = Setup("hdelta", TimeSpan.FromMilliseconds(500));
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIpAndPark(node, device, phone, peripheral);
        var ipHead = Head((await device.WaitForAsync("history_head", 1)).Single());
        Assert.Equal(Seeded, ipHead.Deleted.Count);
        await Task.Delay(800);

        var history = node.Engine!.GetHistory();
        Assert.True(node.Engine.DeleteHistoryEntry(history[0].Key));
        Assert.True(node.Engine.DeleteHistoryEntry(history[1].Key));
        await device.SendAsync("delete", KeysMessage.Serialize(["peer-gone"]).Single());
        Assert.True(await Wait.Until(() => phone.Received("delete").Count == 2));
        await Wait.Quiet(300);
        device.Close();

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        var head = await PromotedHead(phone);
        Assert.Equal(new[] { "peer-gone", history[1].Key, history[0].Key }, head.Deleted);
        Assert.Equal(ClipLinkEngine.PromotedHeadKeys, head.Keys.Count);
        Assert.Equal(history[2].Key, head.Keys[0]);
        Assert.True(LogTap.Contains("delta head to"));
    }

    [Fact]
    public async Task Ip_lost_before_its_head_settled_sends_the_full_ble_head()
    {
        var (node, device, phone, peripheral) = Setup("hfull", TimeSpan.FromSeconds(60));
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIpAndPark(node, device, phone, peripheral);

        device.Close();

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        var head = await PromotedHead(phone);
        Assert.Equal(LinkPolicy.BleHeadDeleted, head.Deleted.Count);
        Assert.Equal(LinkPolicy.BleHeadKeys, head.Keys.Count);
    }

    [Fact]
    public async Task A_fresh_ble_link_gets_a_small_head()
    {
        var (node, device, phone, peripheral) = Setup("hfresh", TimeSpan.FromMilliseconds(1));
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => peripheral.Advertising));

        Assert.True(await phone.DialAsync(node, peripheral));

        var head = await PromotedHead(phone);
        Assert.Equal(LinkPolicy.BleHeadDeleted, head.Deleted.Count);
        Assert.Equal(LinkPolicy.BleHeadKeys, head.Keys.Count);
    }

    [Fact]
    public async Task A_delta_head_received_deletes_only_what_it_lists_and_asks_for_what_is_missing()
    {
        var (node, device, phone, peripheral) = Setup("hrecv", TimeSpan.FromSeconds(60));
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => peripheral.Advertising));
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        var history = node.Engine!.GetHistory();
        var fresh = device.Make("only on the phone", 100);

        var delta = HistoryHead.ForSync([fresh], [history[5].Key]);
        await phone.SendAsync("history_head", JsonSerializer.Serialize(delta));

        Assert.True(await Wait.Until(() => phone.Got("history_request")));
        Assert.Equal(new[] { fresh.Key() }, KeysMessage.Parse(phone.Received("history_request").Single().Payload));
        Assert.Equal(history.Select(item => item.Key).Where(key => key != history[5].Key), node.Engine.GetHistory().Select(item => item.Key));
    }

    [Fact]
    public async Task An_entry_copied_right_after_promotion_goes_before_the_head()
    {
        var (node, device, phone, peripheral) = Setup("horder", TimeSpan.FromSeconds(60));
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIpAndPark(node, device, phone, peripheral);
        await Task.Delay(3500); // the standby's session is proven by the phone's first ping
        // ip_lost (one packet at this V) is still in flight when the entry comes.
        phone.Server!.WriteDelayMs = 300;
        phone.Server.ValueMax = 512;

        node.Engine!.SimulateIpLoss(TimeSpan.FromSeconds(6));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        node.Engine.ShareText("copied now");

        Assert.True(await Wait.Until(() => phone.Got("history_head"), timeoutMs: 20000));
        Assert.True(phone.Got("entry"));
        var types = phone.Types();
        Assert.True(types.IndexOf("entry") < types.IndexOf("history_head"), string.Join(",", types));
        Assert.True(types.IndexOf("ip_lost") < types.IndexOf("entry"), string.Join(",", types));
    }
}
