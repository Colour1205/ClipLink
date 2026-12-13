using System.Net;
using System.Text;
using System.Text.Json;
using ClipboardDaemon.Engine;
using ClipboardDaemon.Networking;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The hot standby's pure rules (docs/ble-wire.md, section 10), against the
// shared vectors: the session tag, ip_lost, the silence rule, dual-send and
// the receiver's order rule.
public class StandbyTests
{
    private static readonly JsonElement V = Get("standby");

    [Fact]
    public void The_cap_and_limits_match_the_vectors()
    {
        Assert.Equal(V.Text("cap"), HandshakeMessage.StandbyCap);
        Assert.Contains(HandshakeMessage.StandbyCap, HandshakeMessage.CurrentCaps);
        var limits = V.GetProperty("limits");
        Assert.Equal(limits.GetProperty("heartbeat_ms").GetInt32(), (int)StandbySignals.Heartbeat.TotalMilliseconds);
        Assert.Equal(limits.GetProperty("ip_silence_ms").GetInt32(), (int)StandbySignals.IpSilence.TotalMilliseconds);
        Assert.Equal(limits.GetProperty("standby_tick_ms").GetInt32(), (int)StandbySignals.Tick.TotalMilliseconds);
        Assert.Equal(limits.GetProperty("dual_send_max_line_bytes").GetInt32(), StandbySignals.DualSendMaxLine);
    }

    [Fact]
    public void The_session_tag_matches_the_vectors()
    {
        Assert.Equal(V.Text("tag"), StandbySignals.SessionTag(V.Hex("session_key")));
        Assert.Equal(V.Text("other_tag"), StandbySignals.SessionTag(V.Hex("other_session_key")));
        Assert.Equal(V.Text("tag_input"), V.Text("tag_prefix") + V.Text("session_key"));
    }

    [Fact]
    public void The_ip_lost_payload_and_line_match_the_vectors_by_value()
    {
        string tag = V.Text("tag");
        Assert.Equal(V.Text("ip_lost_payload"), IpLostMessage.Serialize(tag));
        string line = Encoding.UTF8.GetString(Wire.Envelope(IpLostMessage.Type, IpLostMessage.Serialize(tag)).Span);
        var ours = JsonSerializer.Deserialize<Envelope>(line)!;
        var theirs = JsonSerializer.Deserialize<Envelope>(V.Text("ip_lost_line"))!;
        Assert.Equal(theirs.Type, ours.Type);
        Assert.Equal(IpLostMessage.Parse(theirs.Payload), IpLostMessage.Parse(ours.Payload));
        Assert.Equal(tag, IpLostMessage.Parse(theirs.Payload));
    }

    [Theory]
    [InlineData("{\"Session\":\"0C69C61453A96765\"}")]
    [InlineData("{\"Session\":\"0c69c61453a9676\"}")]
    [InlineData("{\"Session\":\"0c69c61453a96765aa\"}")]
    [InlineData("{\"Session\":12}")]
    [InlineData("{}")]
    [InlineData("[]")]
    [InlineData("not json")]
    [InlineData("")]
    public void A_malformed_ip_lost_is_ignored(string payload)
    {
        Assert.Null(IpLostMessage.Parse(payload));
    }

    [Fact]
    public void An_escaped_ip_lost_still_parses()
    {
        Assert.Equal("0c69c61453a96765", IpLostMessage.Parse("{\"\\u0053ession\":\"0c69c61453a96765\"}"));
    }

    [Fact]
    public void Ip_looks_dead_from_6500_ms_of_silence_with_the_standby_alive()
    {
        var silence = StandbySignals.IpSilence;
        var tick = TimeSpan.FromMilliseconds(1);
        Assert.True(StandbySignals.IpLooksDead(silence, TimeSpan.Zero));
        Assert.False(StandbySignals.IpLooksDead(silence - tick, TimeSpan.Zero));
        Assert.True(StandbySignals.IpLooksDead(silence, silence - tick));
        Assert.False(StandbySignals.IpLooksDead(silence, silence)); // both silent: the watchdog's
    }

    [Fact]
    public void Entries_up_to_4096_bytes_and_every_delete_are_dual_sent()
    {
        Assert.True(StandbySignals.DualSendable("entry", 4096));
        Assert.False(StandbySignals.DualSendable("entry", 4097));
        Assert.True(StandbySignals.DualSendable("delete", 1_000_000));
        Assert.False(StandbySignals.DualSendable("history_head", 10));
        Assert.False(StandbySignals.DualSendable("ble_key", 10));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    [InlineData(2)]
    [InlineData(3)]
    [InlineData(3041)]
    public void The_sealed_line_length_is_its_base64(int plain)
    {
        Assert.Equal(Convert.ToBase64String(new byte[12 + 16 + plain]).Length, StandbySignals.SealedLineBytes(plain));
    }

    [Fact]
    public void An_older_entry_from_the_same_sender_is_history_only()
    {
        var order = new SenderOrder();
        var t = new DateTime(2026, 12, 13, 10, 0, 0, DateTimeKind.Utc);
        Assert.True(order.ShouldApply("phone", t));
        Assert.True(order.ShouldApply("phone", t)); // the same one over the other link: equal is fine
        Assert.False(order.ShouldApply("phone", t.AddMilliseconds(-1)));
        Assert.True(order.ShouldApply("tablet", t.AddHours(-1))); // another sender's clock
        Assert.True(order.ShouldApply("phone", t.AddSeconds(1)));
        Assert.False(order.ShouldApply("phone", t));
    }

    [Fact]
    public void A_local_address_is_gone_when_no_interface_has_it()
    {
        var up = new HashSet<IPAddress> { IPAddress.Parse("192.168.1.5") };
        Assert.False(NetWatch.IsGone(IPAddress.Parse("192.168.1.5"), up));
        Assert.False(NetWatch.IsGone(IPAddress.Parse("::ffff:192.168.1.5"), up));
        Assert.True(NetWatch.IsGone(IPAddress.Parse("10.0.0.7"), up));
        Assert.False(NetWatch.IsGone(IPAddress.Loopback, up));
    }
}
