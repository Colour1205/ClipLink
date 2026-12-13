using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Engine;
using Xunit;
using static ClipLink.EngineTests.BleFallbackEngineTests;

namespace ClipLink.EngineTests;

// How the engine dials over BLE and back to IP: a stranger replaying a
// trusted device's token doesn't back that device off, and a device on BLE
// is still dialled over IP, which takes over while the BLE link drains.
public class BleDialEngineTests
{
    private static readonly byte[] PhoneKey = BleFakes.PhoneKey;

    // Advertises from address until the central dials it.
    private static Task<bool> AdvertiseUntilDialled(FakeCentral central, byte[] token, ulong address)
    {
        int before = central.Connects;
        return Wait.Until(() =>
        {
            if (central.Connects > before) return true;
            central.Advertise(token, address);
            return false;
        });
    }

    [Fact]
    public async Task A_strangers_replayed_token_doesnt_back_the_device_off()
    {
        var (node, device, phone, central) = Setup();
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => central.Scanning));
        byte[] seen = AdvertToken.Make(PhoneKey, AdvertToken.NewSalt());
        central.Next = () => phone.Accept(node.Id, BleFakes.StrangerKey);

        for (int i = 1; i <= BleBackoff.Threshold + 1; i++)
        {
            Assert.True(await AdvertiseUntilDialled(central, seen, 0xBAD000000000 + (ulong)i));
            Assert.True(await Wait.Until(() => central.Last?.Written.LastOrDefault() is [0x80, (byte)CloseReason.Ident]));
        }

        central.Next = () => phone.Accept(node.Id, PhoneKey);
        Assert.True(await AdvertiseUntilDialled(central, AdvertToken.Make(PhoneKey, AdvertToken.NewSalt()), BleFakes.PhoneAddress));
        Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: true }));
    }

    [Fact]
    public async Task A_device_on_ble_is_dialled_over_ip_which_takes_over()
    {
        var node = new TestNode("bleip");
        using var _node = node;
        // The off-LAN loop dials only devices whose key sorts first.
        var device = new RawPeer("bleipb");
        while (string.CompareOrdinal(device.Id, node.Id) >= 0)
        {
            device.Dispose();
            device = new RawPeer("bleipb");
        }
        using var _device = device;
        using var phone = new Phone(device);
        var central = new FakeCentral();
        node.Start(more: options => options with
        {
            BleCentral = central,
            BleKeys = new FixedKeys(device.Id),
            BleFallbackWait = TimeSpan.FromMilliseconds(300),
        });
        // Its address: another loopback one, so it can listen on the node's port.
        Assert.True(node.Engine!.TrustPairingPayload(JsonSerializer.Serialize(new PairingInfo(device.Id, "127.0.0.2"))));
        await LinkOverBle(node, device, phone, central);

        var listener = new TcpListener(IPAddress.Parse("127.0.0.2"), node.Port);
        listener.Start();
        try
        {
            var accepted = device.AcceptAsync(listener);
            Assert.True(await Wait.Until(() => accepted.IsCompleted, timeoutMs: 40_000)); // the loop's next pass
            await accepted;
            await device.SendHeadAsync([]); // proves the IP session

            Assert.True(await Wait.Until(() => Row(node, device.Id) is { Connected: true, OverBluetooth: false }));
            Assert.False(phone.Stream!.HasEnded); // draining, not closed
        }
        finally
        {
            listener.Stop();
        }
    }
}
