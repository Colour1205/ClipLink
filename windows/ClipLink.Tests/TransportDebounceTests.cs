using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.Tests;

// The device row's transport icon (docs/ble-v2-plan.md, section 3.7): an IP
// link that took a BLE link's place shows as IP only after 3 s.
public class TransportDebounceTests
{
    private static readonly DateTime T0 = new(2026, 12, 1, 12, 0, 0, DateTimeKind.Utc);

    [Fact]
    public void An_ip_link_that_replaced_ble_shows_ble_for_three_seconds()
    {
        var icon = new TransportDebounce();
        var ip = new object();
        icon.IpTookOver(ip, T0);

        Assert.True(icon.ShowsBle(ip, T0.AddMilliseconds(2999)));
        Assert.False(icon.ShowsBle(ip, T0.AddSeconds(3)));
        Assert.False(icon.ShowsBle(ip, T0.AddSeconds(1))); // settled for good
    }

    [Fact]
    public void Other_links_and_forgotten_ones_show_as_they_are()
    {
        var icon = new TransportDebounce();
        var ip = new object();
        Assert.False(icon.ShowsBle(ip, T0));

        icon.IpTookOver(ip, T0);
        icon.Forget(ip);

        Assert.False(icon.ShowsBle(ip, T0));
    }
}
