using System.Net;
using System.Net.Sockets;
using ClipboardDaemon.Ble;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// Debug builds' Bluetooth-only mode (EngineOptions.BluetoothOnly): an IP link
// with a device that has BLE keys is closed before it registers, one without
// keeps working, and a BLE link still registers and syncs.
public class BluetoothOnlyEngineTests
{
    internal static (TestNode Node, RawPeer Device, Phone Phone, FakeCentral Central) Setup()
    {
        var node = new TestNode("bleonly");
        var device = new RawPeer("bleonlyb");
        var central = new FakeCentral();
        node.Start(more: options => options with
        {
            BleCentral = central,
            BleKeys = new FixedKeys(device.Id),
            BleFallbackWait = TimeSpan.FromMilliseconds(300),
            BluetoothOnly = true,
        });
        node.Trust(device.Id);
        return (node, device, new Phone(device), central);
    }

    [Fact]
    public async Task An_incoming_ip_link_from_a_bluetooth_device_is_closed()
    {
        var (node, device, phone, _) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        LogTap.Start();
        await device.ConnectAsync(node);

        Assert.True(await Wait.Until(() => LogTap.Contains("refused incoming IP link")));
        await Wait.Quiet();
        Assert.False(BleFallbackEngineTests.Row(node, device.Id)!.Connected);
    }

    [Fact]
    public async Task A_device_without_bluetooth_keys_keeps_ip()
    {
        var (node, device, phone, _) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        using var other = new RawPeer("bleonlyc");
        node.Trust(other.Id);

        await other.ConnectAsync(node);

        Assert.True(await Wait.Until(() => BleFallbackEngineTests.Row(node, other.Id)?.Connected == true));
    }

    [Fact]
    public async Task A_ble_link_still_registers_and_syncs()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        await BleFallbackEngineTests.LinkOverBle(node, device, phone, central);

        Assert.True(await Wait.Until(() => phone.Got("history_head")));
    }
}
