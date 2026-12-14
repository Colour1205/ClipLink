using System.Text.Json;
using ClipboardDaemon.Networking;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.Tests;

// What a link carries (LinkPolicy) and the picture cap from its rate (LinkRate):
// TCP everything; BLE text always, pictures under the cap, files never.
public class LinkPolicyTests
{
    private static readonly DateTime Start = new(2026, 12, 1, 12, 0, 0, DateTimeKind.Utc);

    private static ClipboardEntry Text(int n) => new($"text {n}", "text", "PEER", Start.AddMinutes(n), $"sig-{n}");

    private static ClipboardEntry Image(int n, int rawBytes) =>
        new(Convert.ToBase64String(new byte[rawBytes]), "image", "PEER", Start.AddMinutes(n), $"sig-{n}");

    private static ClipboardEntry File(int n) =>
        new(JsonSerializer.Serialize(new FilePayload($"f{n}.bin", new string('A', 64), 10)), "file", "PEER", Start.AddMinutes(n), $"sig-{n}");

    private static LinkPolicy Ble(double? rate = null) => LinkPolicy.Ble(new LinkRate(rate));

    [Fact]
    public void Tcp_takes_everything()
    {
        Assert.True(LinkPolicy.Tcp.Takes(Text(1)));
        Assert.True(LinkPolicy.Tcp.Takes(Image(2, 5 << 20)));
        Assert.True(LinkPolicy.Tcp.Takes(File(3)));
        Assert.True(LinkPolicy.Tcp.CarriesFiles);
    }

    [Fact]
    public void Ble_takes_text_and_pictures_up_to_the_cap_but_no_files()
    {
        var ble = Ble();
        Assert.True(ble.Takes(Text(1)));
        Assert.True(ble.Takes(Image(2, (int)LinkRate.DefaultCapBytes)));
        Assert.False(ble.Takes(Image(3, (int)LinkRate.DefaultCapBytes + 1)));
        Assert.False(ble.Takes(File(4)));
        Assert.False(ble.CarriesFiles);
    }

    [Theory]
    [InlineData(null, 1L << 20)]
    [InlineData(1000.0, 128L * 1024)]          // slow: the floor
    [InlineData(50_000.0, 1_111_111L)]         // 50 KB/s x 40 s / 1.8
    [InlineData(1_000_000.0, 2L << 20)]        // fast: the ceiling
    public void The_cap_follows_the_rate(double? rate, long cap)
    {
        Assert.Equal(cap, LinkRate.CapFor(rate));
    }

    [Fact]
    public void Small_lines_are_not_measured()
    {
        var rate = new LinkRate();
        rate.Record(LinkRate.MinSampleBytes - 1, TimeSpan.FromMilliseconds(1));
        Assert.Null(rate.BytesPerSecond);
        rate.Record(64_000, TimeSpan.FromSeconds(1));
        Assert.Equal(64_000, rate.BytesPerSecond);
    }

    [Fact]
    public void The_rate_is_an_average_that_moves_toward_new_samples()
    {
        var rate = new LinkRate(seed: 10_000);
        rate.Record(100_000, TimeSpan.FromSeconds(1));
        Assert.InRange(rate.BytesPerSecond!.Value, 10_001, 99_999);
    }

    [Fact]
    public void A_seed_sets_the_first_cap()
    {
        Assert.Equal(LinkRate.CapFor(1000), new LinkRate(seed: 1000).ImageCapBytes);
    }

    [Fact]
    public void A_ble_head_lists_text_and_only_the_newest_picture_that_fits()
    {
        var history = new[] { Text(1), Image(2, 100), Image(3, 100), Image(4, 3 << 20), File(5), Text(6) };
        var listed = Ble().ForHead(history).Select(entry => entry.Key());
        Assert.Equal(new[] { "sig-6", "sig-3", "sig-1" }, listed);
    }

    [Fact]
    public void A_ble_answer_holds_text_up_to_4_kb_and_only_the_newest_picture()
    {
        Assert.Equal(4 * 1024, LinkPolicy.AnswerTextBytes);
        ClipboardEntry Big(int n) => new(new string('x', 1536), "text", "PEER", Start.AddMinutes(n), $"sig-{n}");
        var asked = new[] { Big(1), Big(2), Big(3), Big(4), Image(5, 100), Image(6, 100), Image(7, 100), File(8) };
        var answer = Ble().ForAnswer(asked).Select(entry => entry.Key());
        Assert.Equal(new[] { "sig-7", "sig-4", "sig-3" }, answer);
    }

    [Fact]
    public void A_ble_answer_sends_the_newest_text_even_over_4_kb()
    {
        var huge = new ClipboardEntry(new string('x', 40 * 1024), "text", "PEER", Start.AddMinutes(2), "sig-2");
        Assert.Equal(new[] { "sig-2" }, Ble().ForAnswer(new[] { Text(1), huge }).Select(entry => entry.Key()));
    }

    [Fact]
    public void A_tcp_answer_holds_everything_requested_newest_first()
    {
        var asked = new[] { Text(1), Image(2, 100), Image(3, 100), File(4) };
        Assert.Equal(new[] { "sig-4", "sig-3", "sig-2", "sig-1" }, LinkPolicy.Tcp.ForAnswer(asked).Select(entry => entry.Key()));
    }

    [Fact]
    public void A_tcp_head_lists_everything_newest_first()
    {
        var history = new[] { Text(1), Image(2, 100), File(3) };
        Assert.Equal(new[] { "sig-3", "sig-2", "sig-1" }, LinkPolicy.Tcp.ForHead(history).Select(entry => entry.Key()));
    }

    [Fact]
    public void A_peer_on_ble_is_only_offered_what_the_link_takes()
    {
        var peer = new PeerSync(Legacy25: false, BigFiles: true, Link: Ble());
        Assert.True(peer.Takes(Text(1)));
        Assert.False(peer.Takes(File(2)));
        var head = peer.Head(new[] { Text(1), Image(2, 10), Image(3, 10), File(4) }, Array.Empty<string>());
        Assert.Equal(new[] { "sig-3", "sig-1" }, head.Keys);
    }

    [Fact]
    public void A_head_on_ble_lists_the_newest_20_keys_and_50_tombstones_and_on_tcp_all()
    {
        var history = Enumerable.Range(1, 40).Select(Text).ToList();
        var deleted = Enumerable.Range(1, 300).Select(n => $"gone-{n}").Reverse().ToList();

        var ble = new PeerSync(Legacy25: false, BigFiles: true, Link: Ble()).Head(history, deleted);
        Assert.Equal(Enumerable.Range(21, 20).Reverse().Select(n => $"sig-{n}"), ble.Keys);
        Assert.Equal(deleted.Take(LinkPolicy.BleHeadDeleted), ble.Deleted);

        var tcp = new PeerSync(Legacy25: false, BigFiles: true).Head(history, deleted);
        Assert.Equal(40, tcp.Keys.Count);
        Assert.Equal(300, tcp.Deleted.Count);
    }

    [Theory]
    [InlineData("", 0)]
    [InlineData("QQ==", 1)]
    [InlineData("QUI=", 2)]
    [InlineData("QUJD", 3)]
    public void The_raw_size_comes_from_the_base64_length(string base64, long raw)
    {
        Assert.Equal(raw, LinkPolicy.RawImageBytes(base64));
    }
}
