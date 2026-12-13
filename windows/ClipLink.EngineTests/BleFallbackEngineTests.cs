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
    private static readonly byte[] PhoneKey = BleFakes.PhoneKey;
    private static readonly byte[] StrangerKey = BleFakes.StrangerKey;

    internal static (TestNode Node, RawPeer Device, Phone Phone, FakeCentral Central) Setup()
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

    internal static DeviceListing? Row(TestNode node, string id) => node.Engine!.GetDevices().FirstOrDefault(row => row.PublicKey == id);

    internal static async Task LinkOverBle(TestNode node, RawPeer device, Phone phone, FakeCentral central)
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
