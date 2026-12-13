using ClipboardDaemon.Ble;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Networking;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// This PC as the BLE peripheral a phone dials, and the hot standby
// (docs/ble-v2-plan.md, sections 2, 3 and 8): with no IP the BLE link carries
// traffic; beside IP it is parked and gets only pings and dual-sent lines;
// when IP goes it takes over at once with history_head, and ip_lost when this
// side found the loss; IP back parks it again.
[Collection("engine log")]
public class BleStandbyEngineTests
{
    internal static (TestNode Node, RawPeer Device, PhoneCentral Phone, FakePeripheral Peripheral) Setup(string name = "sb")
    {
        var node = new TestNode(name + "a");
        var device = new RawPeer(name + "b");
        var peripheral = new FakePeripheral();
        node.Start(more: options => options with
        {
            BlePeripheral = peripheral,
            BleKeys = new FixedKeys(device.Id),
        });
        node.Trust(device.Id);
        return (node, device, new PhoneCentral(device), peripheral);
    }

    private static DeviceListing? Row(TestNode node, string id) => BleFallbackEngineTests.Row(node, id);

    private static bool OnIp(TestNode node, string id) => Row(node, id) is { Connected: true, OverBluetooth: false, ConnectedAddress: "127.0.0.1" };

    private static bool OnBle(TestNode node, string id) => Row(node, id) is { Connected: true, OverBluetooth: true };

    private static async Task ConnectIp(TestNode node, RawPeer device, int? port = null)
    {
        await device.ConnectAsync(node, port: port);
        await device.SendHeadAsync([]); // proves the IP session
        Assert.True(await Wait.Until(() => OnIp(node, device.Id)));
    }

    private static async Task Park(TestNode node, RawPeer device, PhoneCentral phone, FakePeripheral peripheral)
    {
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => LogTap.Contains("standby parked")));
    }

    [Fact]
    public async Task With_no_ip_a_phones_ble_link_carries_traffic_at_once()
    {
        var (node, device, phone, peripheral) = Setup("sbno");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => peripheral.Advertising));

        Assert.True(await phone.DialAsync(node, peripheral));

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => phone.Got("history_head")));
        Assert.True(phone.Server!.Subscribed.IsCompletedSuccessfully);
    }

    [Fact]
    public async Task Beside_ip_the_ble_link_is_parked_and_gets_only_dual_sent_lines()
    {
        var (node, device, phone, peripheral) = Setup("sbpark");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);

        await Park(node, device, phone, peripheral);
        await Task.Delay(3500); // a heartbeat or so
        node.Engine!.ShareText("short text");

        Assert.True(await Wait.Until(() => phone.Got("entry")));
        Assert.True(await Wait.Until(() => device.Received("entry").Count == 1));
        Assert.True(OnIp(node, device.Id));
        Assert.All(phone.Types(), type => Assert.Equal("entry", type));
        Assert.False(phone.Stream!.HasEnded);
    }

    [Fact]
    public async Task A_big_entry_is_not_dual_sent_and_a_delete_always_is()
    {
        var (node, device, phone, peripheral) = Setup("sbbig");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        node.Engine!.ShareText(new string('x', 5000));
        Assert.True(await Wait.Until(() => device.Received("entry").Count == 1));
        Assert.True(node.Engine.DeleteHistoryEntry(node.Engine.GetHistory()[0].Key));

        Assert.True(await Wait.Until(() => phone.Got("delete")));
        Assert.False(phone.Got("entry"));
    }

    [Fact]
    public async Task When_ip_closes_the_standby_takes_over_with_history_head()
    {
        var (node, device, phone, peripheral) = Setup("sbprom");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        device.Close();

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => phone.Got("history_head")));
        Assert.True(LogTap.Contains("promoted"));
    }

    [Fact]
    public async Task Simulated_ip_loss_promotes_names_the_lost_session_and_refuses_ip_for_a_while()
    {
        var (node, device, phone, peripheral) = Setup("sbsim");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        string tag = device.SessionTag;
        await Park(node, device, phone, peripheral);

        // Long enough for the standby to prove its session (the phone's first
        // ping, up to 3 s) and the dial below to still be refused.
        node.Engine!.SimulateIpLoss(TimeSpan.FromSeconds(6));

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => phone.Got("ip_lost")));
        Assert.Equal(tag, IpLostMessage.Parse(phone.Received("ip_lost").Single().Payload));
        Assert.True(phone.Got("history_head"));
        Assert.True(LogTap.Contains("[ble] debug: simulating IP loss for 6s"));

        // Closed before the handshake (its address is known) or refused in it.
        using var again = new RawPeer(device);
        try
        {
            await again.ConnectAsync(node);
        }
        catch (Exception)
        {
            // closed before its handshake
        }
        Assert.True(await Wait.Until(() => LogTap.Contains("refused incoming IP link")));
        Assert.True(await Wait.Until(() => LogTap.Contains("[ble] debug: simulated IP loss over"), timeoutMs: 10000));
    }

    [Fact]
    public async Task Ip_lost_with_the_current_tag_closes_ip_and_a_stale_one_is_ignored()
    {
        var (node, device, phone, peripheral) = Setup("sblost");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        await phone.SendAsync(IpLostMessage.Type, IpLostMessage.Serialize("00000000deadbeef"));
        await Wait.Quiet();
        Assert.True(OnIp(node, device.Id));

        await phone.SendAsync(IpLostMessage.Type, IpLostMessage.Serialize(device.SessionTag));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => phone.Got("history_head")));
        await Wait.Quiet();
        Assert.False(phone.Got("ip_lost")); // never sent back
    }

    [Fact]
    public async Task Ip_silent_while_ble_pings_closes_ip()
    {
        var (node, device, phone, peripheral) = Setup("sbsil");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        using var relay = new SilenceableRelay(node.Port);
        await ConnectIp(node, device, relay.Port);
        await Park(node, device, phone, peripheral);

        relay.Silent = true;

        Assert.True(await Wait.Until(() => OnBle(node, device.Id), timeoutMs: 11000));
        Assert.True(LogTap.Contains("while Bluetooth hears it"));
        Assert.True(await Wait.Until(() => phone.Got("ip_lost")));
    }

    [Fact]
    public async Task Ip_and_ble_both_silent_leave_ip_to_the_watchdog()
    {
        var (node, device, phone, peripheral) = Setup("sbboth");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        using var relay = new SilenceableRelay(node.Port);
        await ConnectIp(node, device, relay.Port);
        await Park(node, device, phone, peripheral);

        relay.Silent = true;
        phone.Link!.Muted = true;
        await Task.Delay(9000); // past the silence rule, short of the 15 s watchdog

        Assert.True(OnIp(node, device.Id));
        Assert.False(LogTap.Contains("while Bluetooth hears it"));
    }

    [Fact]
    public async Task A_dual_sent_entry_is_applied_once_and_an_older_one_goes_to_history_only()
    {
        var (node, device, phone, peripheral) = Setup("sbdual");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);
        var newer = device.Make("newer", 10);
        var older = device.Make("older", 5);

        await phone.SendAsync("entry", System.Text.Json.JsonSerializer.Serialize(newer));
        await device.SendAsync("entry", System.Text.Json.JsonSerializer.Serialize(newer));
        Assert.True(await Wait.Until(() => node.Has(newer)));
        await device.SendAsync("entry", System.Text.Json.JsonSerializer.Serialize(older));
        Assert.True(await Wait.Until(() => node.Has(older)));
        await Wait.Quiet();

        Assert.Equal(["newer"], node.Applied);
    }

    [Fact]
    public async Task Ip_back_parks_the_ble_link_again_and_keeps_it()
    {
        var (node, device, phone, peripheral) = Setup("sbback");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));

        await ConnectIp(node, device);

        Assert.True(await Wait.Until(() => LogTap.Contains("standby parked")));
        await Task.Delay(1500); // a few drain ticks
        Assert.False(phone.Stream!.HasEnded);
        device.Close();
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
    }

    [Fact]
    public async Task A_peer_without_the_cap_is_refused_beside_ip_and_drains_after()
    {
        var (node, device, phone, peripheral) = Setup("sbold");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        var oldCaps = HandshakeMessage.CurrentCaps.Where(cap => cap != HandshakeMessage.StandbyCap).ToList();
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral, caps: oldCaps));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));

        await ConnectIp(node, device);
        Assert.True(await Wait.Until(() => LogTap.Contains("the BLE link drains")));

        using var second = new PhoneCentral(device);
        Assert.True(await second.DialAsync(node, peripheral, caps: oldCaps));
        Assert.True(await Wait.Until(() => LogTap.Contains("has an IP link - the BLE link is closed")));
        Assert.True(await Wait.Until(() => second.Stream!.HasEnded));
    }

    [Fact]
    public async Task Ip_replaced_by_ip_then_closed_still_promotes()
    {
        var (node, device, phone, peripheral) = Setup("sbipip");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        using var second = new RawPeer(device);
        await second.ConnectAsync(node);
        await second.SendHeadAsync([]);
        await Wait.Quiet();
        second.Close();

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Untrust_or_block_closes_the_standby(bool block)
    {
        var (node, device, phone, peripheral) = Setup(block ? "sbblk" : "sbunt");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        if (block) node.Engine!.BlockDevice(device.Id);
        else node.Engine!.UntrustDevice(device.Id);

        Assert.True(await Wait.Until(() => phone.Stream!.HasEnded));
    }

    [Fact]
    public async Task The_bluetooth_switch_stops_the_advert_and_closes_the_standby()
    {
        var (node, device, phone, peripheral) = Setup("sbsw");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await ConnectIp(node, device);
        await Park(node, device, phone, peripheral);

        node.Engine!.SetBluetooth(false);

        Assert.False(peripheral.Advertising);
        Assert.True(await Wait.Until(() => phone.Stream!.HasEnded));
        Assert.True(OnIp(node, device.Id));
        node.Engine.SetBluetooth(true);
        Assert.True(await Wait.Until(() => peripheral.Advertising));
    }

    [Fact]
    public async Task It_advertises_only_with_a_key_in_use_and_a_keyed_trusted_device()
    {
        var node = new TestNode("sbadv");
        var device = new RawPeer("sbadvb");
        using var _node = node;
        using var _device = device;
        var peripheral = new FakePeripheral();
        node.Start(more: options => options with { BlePeripheral = peripheral, BleKeys = new FixedKeys(device.Id) });

        await Task.Delay(1500);
        Assert.False(peripheral.Advertising); // nobody trusted

        node.Trust(device.Id);
        Assert.True(await Wait.Until(() => peripheral.Advertising));

        var keyless = new TestNode("sbnokey");
        using var _keyless = keyless;
        var other = new FakePeripheral();
        keyless.Start(more: options => options with { BlePeripheral = other, BleKeys = NoBleKeys.Instance });
        keyless.Trust(device.Id);
        await Task.Delay(1500);
        Assert.False(other.Advertising);
    }

    [Fact]
    public async Task A_stranger_central_gets_close_4_and_no_link()
    {
        var (node, device, phone, peripheral) = Setup("sbstr");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        Assert.False(await phone.DialAsync(node, peripheral, signKey: BleFakes.StrangerKey));

        Assert.True(await Wait.Until(() => phone.Stream!.EndedWith is { ByPeer: true, Reason: (byte)CloseReason.Ident }));
        Assert.False(Row(node, device.Id)!.Connected);
    }

    [Fact]
    public async Task Writes_completing_out_of_order_are_put_back_in_order()
    {
        var (node, device, phone, peripheral) = Setup("sbord");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        Assert.True(await phone.DialAsync(node, peripheral, shuffled: true));
        await phone.SendAsync("entry", System.Text.Json.JsonSerializer.Serialize(device.Make(new string('y', 400), 3)));

        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        Assert.True(await Wait.Until(() => node.Applied.Count == 1));
        Assert.True(phone.Server!.Swaps > 0);
    }
}
