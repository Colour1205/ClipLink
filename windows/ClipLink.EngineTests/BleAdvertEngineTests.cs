using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.EngineTests;

// The token this PC advertises as a peripheral (docs/ble-wire.md, sections 2
// and 4): made from its own key in use, and drawn again when the advert
// starts again.
[Collection("engine log")]
public class BleAdvertEngineTests
{
    [Fact]
    public async Task The_advert_carries_a_token_made_from_this_pcs_own_key()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("advtok");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;

        Assert.True(await Wait.Until(() => peripheral.Advertising));

        byte[] token = peripheral.Token!;
        Assert.Equal(AdvertToken.Length, token.Length);
        Assert.True(AdvertToken.Matches(BleFakes.CentralKey, token));
        Assert.False(AdvertToken.Matches(BleFakes.PhoneKey, token));
    }

    [Fact]
    public async Task An_advert_that_starts_again_has_a_new_salt()
    {
        var (node, device, phone, peripheral) = BleStandbyEngineTests.Setup("advsalt");
        using var _node = node;
        using var _device = device;
        using var _phone = phone;
        Assert.True(await Wait.Until(() => peripheral.Advertising));
        byte[] first = peripheral.Token!;

        node.Engine!.SetBluetooth(false);
        Assert.True(await Wait.Until(() => !peripheral.Advertising));
        await Task.Delay(1500); // a tick with no advert lets the salt go
        node.Engine.SetBluetooth(true);

        Assert.True(await Wait.Until(() => peripheral.Advertising));
        Assert.False(first.AsSpan().SequenceEqual(peripheral.Token));
        Assert.True(AdvertToken.Matches(BleFakes.CentralKey, peripheral.Token!));
    }
}
