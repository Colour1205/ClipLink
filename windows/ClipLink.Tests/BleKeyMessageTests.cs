using ClipboardDaemon.Networking;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The ble_key and ble_key_ack payloads (docs/ble-wire.md, section 3).
public class BleKeyMessageTests
{
    private static readonly System.Text.Json.JsonElement V = Get("ble_key");

    [Fact]
    public void The_payloads_match_the_vectors()
    {
        Assert.Equal(V.Text("envelope_payload"), BleKeyMessage.SerializeKey(V.Hex("key"), 1));
        Assert.Equal(V.Text("ack_payload"), BleKeyMessage.SerializeAck(1));
    }

    [Fact]
    public void The_vectors_parse_back()
    {
        var key = BleKeyMessage.ParseKey(V.Text("envelope_payload"));
        Assert.NotNull(key);
        Assert.Equal(V.Hex("key"), key.Bytes);
        Assert.Equal(1u, key.Gen);
        Assert.Equal(1u, BleKeyMessage.ParseAck(V.Text("ack_payload")));
    }

    [Theory]
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwd\",\"Gen\":1}")] // 30 bytes
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gIQ==\",\"Gen\":1}")] // 34 bytes
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\",\"Gen\":0}")]
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\",\"Gen\":4294967296}")]
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\",\"Gen\":1.5}")]
    [InlineData("{\"Key\":\"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=\",\"Gen\":\"1\"}")]
    [InlineData("{\"Key\":\"not base64!\",\"Gen\":1}")]
    [InlineData("{\"Gen\":1}")]
    [InlineData("[]")]
    [InlineData("not json")]
    [InlineData("")]
    [InlineData(null)]
    public void A_bad_key_is_dropped(string? payload)
    {
        Assert.Null(BleKeyMessage.ParseKey(payload));
    }

    [Fact]
    public void The_largest_gen_is_taken()
    {
        Assert.Equal(uint.MaxValue, BleKeyMessage.ParseAck("{\"Gen\":4294967295}"));
        Assert.Null(BleKeyMessage.ParseAck("{\"Gen\":0}"));
    }
}
