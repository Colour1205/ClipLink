using ClipboardDaemon.Networking;
using ClipLink.Tests;
using Xunit;

namespace ClipLink.EngineTests;

// The sim-loss field test (commit 078c562): when IP went, ip_lost waited
// behind a history_head of tens of KB, and a BLE packet the phone lost
// mid-line ended the PC's read loop with a FormatException instead of the
// segment layer's own reason.
[Collection("engine log")]
public class BleLossEngineTests
{
    private static bool OnIp(TestNode node, string id) =>
        BleFallbackEngineTests.Row(node, id) is { Connected: true, OverBluetooth: false };

    private static bool OnBle(TestNode node, string id) =>
        BleFallbackEngineTests.Row(node, id) is { Connected: true, OverBluetooth: true };

    [Fact]
    public async Task Simulated_ip_loss_sends_ip_lost_ahead_of_history_head()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("slord");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        await device.ConnectAsync(node);
        await device.SendHeadAsync([]);
        Assert.True(await Wait.Until(() => OnIp(node, device.Id)));
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => LogTap.Contains("standby parked")));

        node.Engine!.SimulateIpLoss(TimeSpan.FromSeconds(3));

        Assert.True(await Wait.Until(() => phone.Got("ip_lost") && phone.Got("history_head")));
        var types = phone.Types();
        Assert.True(types.IndexOf(IpLostMessage.Type) < types.IndexOf("history_head"));
    }

    [Fact]
    public async Task A_packet_lost_mid_line_ends_the_link_by_its_sequence_not_a_format_error()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("sllost");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        LogTap.Start();
        Assert.True(await phone.DialAsync(node, peripheral));
        Assert.True(await Wait.Until(() => OnBle(node, device.Id)));
        await Wait.Quiet();

        int written = 0;
        phone.Link!.Loses = _ => Interlocked.Increment(ref written) == 3;
        _ = phone.SendAsync("entry", System.Text.Json.JsonSerializer.Serialize(device.Make(new string('q', 600), 9)));

        Assert.True(await Wait.Until(() => LogTap.Contains("stream ended: self Window")));
        Assert.True(await Wait.Until(() => LogTap.Contains("ended mid-line")));
        Assert.True(await Wait.Until(() => !OnBle(node, device.Id)));
        Assert.False(LogTap.Contains("FormatException"));
        Assert.Empty(node.Applied);
    }
}
