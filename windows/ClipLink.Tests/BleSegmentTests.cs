using System.Text.Json;
using ClipboardDaemon.Ble;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The segment layer (docs/ble-wire.md, section 6): sizes, encoding, decoding
// and the receiver's reorder rules, against the shared vectors.
public class BleSegmentTests
{
    private static readonly JsonElement V = Get("segments");

    [Fact]
    public void Payload_max_follows_v()
    {
        foreach (var pair in V.GetProperty("segment_payload_max").EnumerateObject())
        {
            Assert.Equal(pair.Value.GetInt32(), SegmentCodec.PayloadMax(int.Parse(pair.Name)));
        }
    }

    public static TheoryData<string> EncodeCases() => Names("encode");

    [Theory]
    [MemberData(nameof(EncodeCases))]
    public void Encode_matches(string name)
    {
        var c = Case("encode", name);
        int seq = c.GetProperty("first_seq").GetInt32();
        var packets = SegmentCodec.Split(c.Hex("data"), c.GetProperty("v").GetInt32(), ref seq);
        Assert.Equal(c.GetProperty("packets").EnumerateArray().Select(p => p.GetString()), packets.Select(ToHex));
        Assert.Equal(c.GetProperty("next_seq").GetInt32(), seq);
    }

    [Fact]
    public void Close_packets_match()
    {
        foreach (var pair in V.GetProperty("close").EnumerateObject())
        {
            Assert.Equal(pair.Value.GetString(), ToHex(SegmentCodec.Close((CloseReason)byte.Parse(pair.Name))));
        }
    }

    [Fact]
    public void Decode_matches()
    {
        foreach (var c in V.GetProperty("decode").EnumerateArray())
        {
            var segment = SegmentCodec.Decode(c.Hex("packet"));
            switch (c.Text("kind"))
            {
                case "data":
                    Assert.Equal(SegmentKind.Data, segment.Kind);
                    Assert.Equal(c.GetProperty("seq").GetInt32(), segment.Seq);
                    Assert.Equal(c.Text("payload"), ToHex(segment.Payload.ToArray()));
                    break;
                case "close":
                    Assert.Equal(SegmentKind.Close, segment.Kind);
                    Assert.Equal(c.GetProperty("reason").GetInt32(), segment.Reason);
                    break;
                default:
                    Assert.Equal(SegmentKind.Ignore, segment.Kind);
                    break;
            }
        }
    }

    [Fact]
    public void An_empty_data_packet_is_never_made()
    {
        Assert.Throws<ArgumentException>(() => SegmentCodec.Data(0, ReadOnlySpan<byte>.Empty));
    }

    public static TheoryData<string> ReorderCases() => Names("reorder");

    [Theory]
    [MemberData(nameof(ReorderCases))]
    public void Reorder_matches(string name)
    {
        var c = Case("reorder", name);
        var delivered = new List<byte>();
        var buffer = new ReorderBuffer(payload => delivered.AddRange(payload.ToArray()), c.GetProperty("next").GetInt32());
        foreach (var step in c.GetProperty("steps").EnumerateArray())
        {
            buffer.Push(step.Hex("packet"), step.GetProperty("t_ms").GetInt64());
        }
        if (c.GetProperty("tick_ms") is { ValueKind: JsonValueKind.Number } tick) buffer.Tick(tick.GetInt64());

        var expect = c.GetProperty("expect");
        Assert.Equal(expect.Text("delivered"), ToHex(delivered.ToArray()));
        Assert.Equal(expect.GetProperty("next").GetInt32(), buffer.Next);
        var close = expect.GetProperty("close");
        if (close.ValueKind == JsonValueKind.Null)
        {
            Assert.Null(buffer.Closed);
        }
        else
        {
            Assert.Equal(new StreamClose(close.Text("by") == "peer", (byte)close.GetProperty("reason").GetInt32()), buffer.Closed);
        }
    }

    [Fact]
    public void Over_4_MiB_unread_closes()
    {
        long unread = ReorderBuffer.MaxUnreadBytes;
        var buffer = new ReorderBuffer(_ => { }, unreadBytes: () => unread);
        buffer.Push(new byte[] { 0x01, 0x41 }, 0); // parked: one byte more than allowed
        Assert.Equal(new StreamClose(false, (byte)CloseReason.Overflow), buffer.Closed);
    }

    [Fact]
    public void At_4_MiB_unread_stays_open()
    {
        var buffer = new ReorderBuffer(_ => { }, unreadBytes: () => ReorderBuffer.MaxUnreadBytes);
        buffer.Push(new byte[] { 0x00, 0x41 }, 0);
        Assert.Null(buffer.Closed);
    }

    private static JsonElement Case(string section, string name) =>
        V.GetProperty(section).EnumerateArray().Single(c => c.Text("name") == name);

    private static TheoryData<string> Names(string section)
    {
        var data = new TheoryData<string>();
        foreach (var c in Get("segments").GetProperty(section).EnumerateArray()) data.Add(c.Text("name"));
        return data;
    }
}
