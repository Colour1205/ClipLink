using ClipboardDaemon.Ble;
using Xunit;
using static ClipLink.Tests.BleVectors;

namespace ClipLink.Tests;

// The UUIDs, the advert bytes and the token (docs/ble-wire.md, sections 1, 2
// and 4), against the shared vectors.
public class BleAdvertTests
{
    [Fact]
    public void The_uuids_are_the_spec_ones()
    {
        var uuids = Get("uuids");
        Assert.Equal(Guid.Parse(uuids.Text("service")), BleUuids.Service);
        Assert.Equal(Guid.Parse(uuids.Text("rx")), BleUuids.Rx);
        Assert.Equal(Guid.Parse(uuids.Text("tx")), BleUuids.Tx);
        Assert.Equal(Guid.Parse(uuids.Text("cccd")), BleUuids.Cccd);
        Assert.Equal(uuids.Text("service_le_hex"), ToHex(BleUuids.ServiceLittleEndian()));
    }

    [Fact]
    public void The_token_matches_the_vector()
    {
        var advert = Get("advert");
        byte[] token = AdvertToken.Make(advert.Hex("key"), advert.Hex("salt"));
        Assert.Equal(advert.Text("token"), ToHex(token));
    }

    [Fact]
    public void A_token_matches_its_key_and_no_other()
    {
        var advert = Get("advert");
        byte[] token = advert.Hex("token");
        Assert.True(AdvertToken.Matches(advert.Hex("key"), token));
        Assert.False(AdvertToken.Matches(advert.Hex("non_matching_key"), token));
        Assert.False(AdvertToken.Matches(advert.Hex("key"), token[..5]));
    }

    [Fact]
    public void Each_new_salt_is_three_bytes()
    {
        Assert.Equal(AdvertToken.SaltLength, AdvertToken.NewSalt().Length);
    }

    [Fact]
    public void The_packets_match_the_vectors()
    {
        var advert = Get("advert");
        Assert.Equal(advert.Text("primary"), ToHex(AdvertPackets.Primary()));
        Assert.Equal(advert.Text("scan_response"), ToHex(AdvertPackets.ScanResponse(advert.Hex("token"))));
    }

    [Fact]
    public void The_token_is_read_from_windows_service_data()
    {
        var advert = Get("advert");
        byte[] scanResponse = advert.Hex("scan_response");
        // A Windows 0x21 section's data: everything after the length and type bytes.
        byte[]? token = AdvertPackets.TokenFromServiceData(scanResponse[2..]);
        Assert.Equal(advert.Text("service_data_value"), ToHex(token!));
    }

    [Fact]
    public void Service_data_that_is_not_clip_link_or_not_six_bytes_is_tokenless()
    {
        byte[] data = Get("advert").Hex("scan_response")[2..];
        Assert.Null(AdvertPackets.TokenFromServiceData(data[..^1]));
        byte[] otherUuid = (byte[])data.Clone();
        otherUuid[0] ^= 0xFF;
        Assert.Null(AdvertPackets.TokenFromServiceData(otherUuid));
    }

    // A PC advert as a phone captured it (advert and scan response joined):
    // Windows' flags, 0x180A, another app's 128-bit service and the ClipLink
    // 0x21 service data with the token; the ClipLink UUID list is missing.
    private const string CapturedPcAdvert =
        "02011a" + "03030a18" + "110724e67fa88ab71c8e7d423e7ecd501d3e"
        + "1721" + "69fe7bab6424549a0946c4e600000681" + "a1b2c36a8b76";

    [Fact]
    public void The_token_is_read_from_a_captured_pc_advert()
    {
        byte[] raw = Convert.FromHexString(CapturedPcAdvert);
        byte[]? token = null;
        for (int at = 0; at + 1 < raw.Length && raw[at] > 0; at += 1 + raw[at])
        {
            if (raw[at + 1] == AdvertPackets.ServiceData128Type) token = AdvertPackets.TokenFromServiceData(raw.AsSpan(at + 2, raw[at] - 1));
        }
        Assert.Equal("a1b2c36a8b76", ToHex(token!));
        Assert.True(AdvertToken.Matches(Get("advert").Hex("key"), token));
    }
}
