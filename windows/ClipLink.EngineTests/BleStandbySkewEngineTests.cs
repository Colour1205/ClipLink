using System.Text.Json;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// The moments the two sides disagree about the standby (docs/ble-wire.md,
// section 10.4): the phone promoted first while this PC still holds the link
// parked, or this PC parks a link that still had work in flight.
[Collection("engine log")]
public class BleStandbySkewEngineTests
{
    private static DeviceListing? Row(TestNode node, string id) => BleFallbackEngineTests.Row(node, id);

    private static bool OnIp(TestNode node, string id) => Row(node, id) is { Connected: true, OverBluetooth: false, ConnectedAddress: "127.0.0.1" };

    private static bool OnBle(TestNode node, string id) => Row(node, id) is { Connected: true, OverBluetooth: true };

    private static async Task ParkBesideIp(TestNode node, RawPeer device, PhoneCentral phone, FakePeripheral peripheral)
    {
        await device.ConnectAsync(node);
        await device.SendHeadAsync([]);
        Assert.True(await Wait.Until(() => OnIp(node, device.Id)));
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => LogTap.Contains("standby parked")));
    }

    private static bool Asked(List<Envelope> requests, ClipboardEntry entry) =>
        requests.Any(request => RawPeer.KeysOf(request).Contains(entry.Key()));

    [Fact]
    public async Task A_head_on_the_parked_link_is_kept_and_answered_once_it_is_promoted()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("skhead");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ParkBesideIp(node, device, phone, peripheral);
        var missing = device.Make("only on the phone", 7);

        await phone.SendAsync("history_head", JsonSerializer.Serialize(HistoryHead.ForSync([missing], [])));
        await phone.SendAsync(IpLostMessage.Type, IpLostMessage.Serialize(device.SessionTag));

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => Asked(phone.Received("history_request"), missing)));
    }

    [Fact]
    public async Task An_unpair_on_the_parked_link_is_obeyed()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("skunp");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ParkBesideIp(node, device, phone, peripheral);

        await phone.SendAsync("unpair", "");

        Assert.True(await Wait.Until(() => Row(node, device.Id) is null or { Trusted: false }));
        Assert.True(await Wait.Until(() => phone.Stream!.HasEnded));
    }

    [Fact]
    public async Task Parking_a_link_asks_again_over_ip_for_what_it_was_asked_and_never_sent()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("skpend");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        var missing = device.Make("asked over bluetooth", 9);
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        await phone.SendAsync("history_head", JsonSerializer.Serialize(HistoryHead.ForSync([missing], [])));
        Assert.True(await Wait.Until(() => Asked(phone.Received("history_request"), missing)));

        // IP comes back before the phone answered: the BLE link is parked.
        await device.ConnectAsync(node);
        await device.SendHeadAsync([missing]);

        Assert.True(await Wait.Until(() => Asked(device.Received("history_request"), missing)));
        Assert.False(phone.Stream!.HasEnded);
    }

    [Fact]
    public async Task Ip_taking_over_from_ble_shows_on_the_row_after_three_seconds()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("skicon");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));

        await device.ConnectAsync(node);
        await device.SendHeadAsync([]);
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { ConnectedAddress: "127.0.0.1" }));

        Assert.True(OnBle(node, device.Id));
        Assert.True(await Wait.Until(() => OnIp(node, device.Id), timeoutMs: 6000));
    }

    [Fact]
    public async Task Without_the_cap_an_older_entry_is_still_applied()
    {
        var node = new TestNode("skord");
        var device = new RawPeer("skordb");
        using var _node = node;
        using var _device = device;
        node.Start();
        node.Trust(device.Id);
        var oldCaps = HandshakeMessage.CurrentCaps.Where(cap => cap != HandshakeMessage.StandbyCap).ToList();
        await device.ConnectAsync(node, caps: oldCaps);
        await device.SendHeadAsync([]);

        await device.SendAsync("entry", JsonSerializer.Serialize(device.Make("newer", 10)));
        Assert.True(await Wait.Until(() => node.Applied.Count == 1));
        await device.SendAsync("entry", JsonSerializer.Serialize(device.Make("older", 5)));

        Assert.True(await Wait.Until(() => node.Applied.Count == 2));
        Assert.Equal(["newer", "older"], node.Applied);
    }
}
