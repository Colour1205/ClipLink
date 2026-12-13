using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// Windows reports a scan response apart from its advert; AdvertJoin puts the
// token back with the advert (same address and type, within 10 s), and lets
// an advert go tokenless once no response came for 2 s.
public class AdvertJoinTests
{
    private static readonly DateTime T0 = new(2026, 12, 12, 9, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);
    private static readonly byte[] Token = [1, 2, 3, 4, 5, 6];

    [Fact]
    public void A_response_after_its_advert_gives_the_token()
    {
        var join = new AdvertJoin();
        Assert.Null(join.Primary(5, BleAddressType.Random, At(0)));
        var advert = join.Response(5, BleAddressType.Random, Token, At(0.05));
        Assert.NotNull(advert);
        Assert.Equal(Token, advert!.Token);
        Assert.Equal(5ul, advert.Address);
        Assert.Equal(BleAddressType.Random, advert.AddressType);
    }

    [Fact]
    public void An_advert_after_its_response_gives_the_token()
    {
        var join = new AdvertJoin();
        Assert.Null(join.Response(5, BleAddressType.Random, Token, At(0)));
        Assert.Equal(Token, join.Primary(5, BleAddressType.Random, At(1))!.Token);
    }

    [Fact]
    public void Another_address_or_type_doesnt_join()
    {
        var join = new AdvertJoin();
        join.Primary(5, BleAddressType.Random, At(0));
        Assert.Null(join.Response(6, BleAddressType.Random, Token, At(0)));
        Assert.Null(join.Response(5, BleAddressType.Public, Token, At(0)));
    }

    [Fact]
    public void An_old_response_doesnt_join()
    {
        var join = new AdvertJoin();
        join.Response(5, BleAddressType.Random, Token, At(0));
        var advert = join.Primary(5, BleAddressType.Random, At(11));
        Assert.Null(advert); // and no token: it waits for a fresh response first
    }

    [Fact]
    public void With_no_response_for_2_s_the_advert_goes_tokenless()
    {
        var join = new AdvertJoin();
        Assert.Null(join.Primary(5, BleAddressType.Random, At(0)));
        Assert.Null(join.Primary(5, BleAddressType.Random, At(1.9)));
        var advert = join.Primary(5, BleAddressType.Random, At(2));
        Assert.NotNull(advert);
        Assert.Null(advert!.Token);
    }

    [Fact]
    public void A_response_without_a_token_is_ignored()
    {
        var join = new AdvertJoin();
        join.Primary(5, BleAddressType.Random, At(0));
        Assert.Null(join.Response(5, BleAddressType.Random, null, At(0)));
    }
}
