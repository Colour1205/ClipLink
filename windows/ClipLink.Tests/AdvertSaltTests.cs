using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// When this PC's advert salt is drawn again (AdvertSalt, docs/ble-wire.md
// section 4): every 10 minutes, never while a central is connected, and at
// each new start.
public class AdvertSaltTests
{
    private static readonly DateTime T0 = new(2026, 12, 14, 12, 0, 0, DateTimeKind.Utc);

    private static AdvertSalt Counting()
    {
        byte next = 0;
        return new AdvertSalt(() => [++next, 0, 0]);
    }

    [Fact]
    public void The_salt_holds_for_ten_minutes()
    {
        var salt = Counting();
        byte[] first = salt.Current(T0, busy: false);
        Assert.Same(first, salt.Current(T0 + AdvertSalt.Every - TimeSpan.FromSeconds(1), busy: false));
        Assert.NotSame(first, salt.Current(T0 + AdvertSalt.Every, busy: false));
    }

    [Fact]
    public void A_connected_central_keeps_the_salt()
    {
        var salt = Counting();
        byte[] first = salt.Current(T0, busy: false);
        Assert.Same(first, salt.Current(T0 + TimeSpan.FromHours(1), busy: true));
        Assert.NotSame(first, salt.Current(T0 + TimeSpan.FromHours(1), busy: false));
    }

    [Fact]
    public void A_stopped_advert_draws_a_new_salt_at_its_next_start()
    {
        var salt = Counting();
        byte[] first = salt.Current(T0, busy: false);
        salt.Reset();
        Assert.NotSame(first, salt.Current(T0, busy: true));
    }

    [Fact]
    public void A_rotated_salt_gives_a_token_that_still_matches_the_key()
    {
        byte[] key = new byte[32];
        var salt = new AdvertSalt();
        byte[] a = AdvertToken.Make(key, salt.Current(T0, busy: false));
        byte[] b = AdvertToken.Make(key, salt.Current(T0 + AdvertSalt.Every, busy: false));
        Assert.True(AdvertToken.Matches(key, a));
        Assert.True(AdvertToken.Matches(key, b));
    }
}
