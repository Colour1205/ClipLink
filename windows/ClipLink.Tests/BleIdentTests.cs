using ClipboardDaemon.Ble;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The Ident exchange (docs/ble-wire.md, section 5), against the shared vectors.
public class BleIdentTests
{
    private static readonly System.Text.Json.JsonElement V = Get("ident");
    private static byte[] Kp => V.Hex("k_peripheral");
    private static byte[] Kc => V.Hex("k_central");
    private static byte[] Stranger => V.Hex("k_stranger");
    private static byte[] Nc => V.Hex("nc");
    private static byte[] Np => V.Hex("np");

    [Fact]
    public void The_messages_match_the_vectors()
    {
        Assert.Equal(V.Text("c1"), ToHex(BleIdent.C1(Nc)));
        Assert.Equal(V.Text("p1"), ToHex(BleIdent.P1(Kp, Nc, Np)));
        Assert.Equal(V.Text("c2"), ToHex(BleIdent.C2(Kc, Nc, Np)));
        Assert.Equal(V.Text("p2"), ToHex(BleIdent.P2()));
        Assert.Equal(V.Text("p1_with_stranger_key"), ToHex(BleIdent.P1(Stranger, Nc, Np)));
        Assert.Equal(V.Text("c2_with_stranger_key"), ToHex(BleIdent.C2(Stranger, Nc, Np)));
    }

    [Fact]
    public void Each_side_stream_is_its_messages_in_order()
    {
        Assert.Equal(V.Text("central_stream_bytes"), ToHex([.. BleIdent.C1(Nc), .. BleIdent.C2(Kc, Nc, Np)]));
        Assert.Equal(V.Text("peripheral_stream_bytes"), ToHex([.. BleIdent.P1(Kp, Nc, Np), .. BleIdent.P2()]));
    }

    [Fact]
    public void The_central_finds_which_key_signed_p1()
    {
        Assert.Equal(1, BleIdent.MatchP1(V.Hex("p1"), Nc, [Stranger, Kp]));
        Assert.Equal(-1, BleIdent.MatchP1(V.Hex("p1_with_stranger_key"), Nc, [Kp, Kc]));
    }

    [Fact]
    public void The_peripheral_finds_which_key_signed_c2()
    {
        Assert.Equal(0, BleIdent.MatchC2(V.Hex("c2"), Nc, Np, [Kc]));
        Assert.Equal(-1, BleIdent.MatchC2(V.Hex("c2_with_stranger_key"), Nc, Np, [Kc, Kp]));
    }

    [Fact]
    public void A_wrong_first_byte_or_length_fails()
    {
        byte[] p1 = V.Hex("p1");
        p1[0] = 0x03;
        Assert.Equal(-1, BleIdent.MatchP1(p1, Nc, [Kp]));
        Assert.Equal(-1, BleIdent.MatchP1(V.Hex("p1")[..^1], Nc, [Kp]));
        byte[] c2 = V.Hex("c2");
        c2[0] = 0x01;
        Assert.Equal(-1, BleIdent.MatchC2(c2, Nc, Np, [Kc]));
        Assert.Null(BleIdent.ReadC1(V.Hex("c2")));
        Assert.False(BleIdent.IsP2([0x05]));
    }

    [Fact]
    public void The_nonces_are_read_back()
    {
        Assert.Equal(Nc, BleIdent.ReadC1(V.Hex("c1")));
        Assert.Equal(Np, BleIdent.ReadP1Nonce(V.Hex("p1")));
        Assert.True(BleIdent.IsP2(V.Hex("p2")));
        Assert.Equal(BleIdent.NonceLength, BleIdent.NewNonce().Length);
    }
}
