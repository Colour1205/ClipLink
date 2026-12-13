using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.Tests;

// Which link wins (design section 1, "Back to IP"), and when a replaced BLE
// link closes.
public class LinkPrecedenceTests
{
    [Fact]
    public void Ble_never_replaces_ip()
    {
        Assert.Equal(Precedence.Refuse, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Tcp, existingProven: true));
        Assert.Equal(Precedence.Refuse, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Tcp, existingProven: false));
    }

    [Fact]
    public void Ble_beside_ip_is_parked_when_both_named_the_standby_cap()
    {
        Assert.Equal(Precedence.Standby, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Tcp, existingProven: true, standbyCap: true));
        Assert.Equal(Precedence.Standby, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Tcp, existingProven: false, standbyCap: true));
        Assert.Equal(Precedence.Defer, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Ble, existingProven: true, standbyCap: true));
        Assert.Equal(Precedence.Take, LinkPrecedence.Decide(LinkTransport.Ble, null, existingProven: false, standbyCap: true));
    }

    [Fact]
    public void A_parked_standby_has_no_timer()
    {
        Assert.False(DrainRule.ShouldClose(lineInFlight: false, TimeSpan.FromHours(5), standby: true));
        Assert.False(DrainRule.ShouldClose(lineInFlight: true, TimeSpan.FromSeconds(60), standby: true));
    }

    [Fact]
    public void A_new_link_waits_for_its_proof_before_replacing_a_proven_one()
    {
        Assert.Equal(Precedence.Defer, LinkPrecedence.Decide(LinkTransport.Tcp, LinkTransport.Ble, existingProven: true));
        Assert.Equal(Precedence.Defer, LinkPrecedence.Decide(LinkTransport.Tcp, LinkTransport.Tcp, existingProven: true));
        Assert.Equal(Precedence.Defer, LinkPrecedence.Decide(LinkTransport.Ble, LinkTransport.Ble, existingProven: true));
    }

    [Fact]
    public void Otherwise_the_new_link_takes_over()
    {
        Assert.Equal(Precedence.Take, LinkPrecedence.Decide(LinkTransport.Tcp, null, existingProven: false));
        Assert.Equal(Precedence.Take, LinkPrecedence.Decide(LinkTransport.Ble, null, existingProven: false));
        Assert.Equal(Precedence.Take, LinkPrecedence.Decide(LinkTransport.Tcp, LinkTransport.Ble, existingProven: false));
    }

    [Fact]
    public void Only_ble_replaced_by_ip_drains()
    {
        Assert.True(LinkPrecedence.Drains(LinkTransport.Tcp, LinkTransport.Ble));
        Assert.False(LinkPrecedence.Drains(LinkTransport.Tcp, LinkTransport.Tcp));
        Assert.False(LinkPrecedence.Drains(LinkTransport.Ble, LinkTransport.Ble));
    }

    [Fact]
    public void A_drained_link_closes_once_idle_after_30_s_or_at_60_s_regardless()
    {
        Assert.False(DrainRule.ShouldClose(lineInFlight: false, TimeSpan.FromSeconds(29)));
        Assert.True(DrainRule.ShouldClose(lineInFlight: false, TimeSpan.FromSeconds(30)));
        Assert.False(DrainRule.ShouldClose(lineInFlight: true, TimeSpan.FromSeconds(59)));
        Assert.True(DrainRule.ShouldClose(lineInFlight: true, TimeSpan.FromSeconds(60)));
    }
}
