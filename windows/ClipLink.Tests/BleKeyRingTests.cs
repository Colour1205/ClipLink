using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.Tests;

// The BLE key rules (docs/ble-wire.md, section 3, BleKeyRing): which of this
// PC's keys is in use, how a peer's new key replaces the old one, and when
// this PC's key is sent.
public class BleKeyRingTests
{
    private static readonly DateTime T0 = new(2026, 12, 12, 9, 0, 0, DateTimeKind.Utc);
    private static readonly byte[] KeyA = Enumerable.Repeat((byte)0xA1, 32).ToArray();
    private static readonly byte[] KeyB = Enumerable.Repeat((byte)0xB2, 32).ToArray();

    private sealed class Clock
    {
        public DateTime Now = T0;
    }

    private static (BleKeyRing Ring, Clock Clock) NewRing()
    {
        var clock = new Clock();
        var ring = new BleKeyRing(now: () => clock.Now);
        Assert.True(ring.EnsureOwn());
        return (ring, clock);
    }

    [Fact]
    public void The_first_key_is_gen_1_and_in_use_at_once()
    {
        var (ring, _) = NewRing();
        Assert.False(ring.EnsureOwn());
        Assert.Equal(1u, ring.Newest!.Gen);
        Assert.Equal(BleKeyRing.KeyLength, ring.Newest.Key.Length);
        Assert.Equal(ring.Newest.Key, ring.OwnInUse());
    }

    [Fact]
    public void A_new_key_is_used_once_every_ble_peer_acked_it()
    {
        var (ring, _) = NewRing();
        ring.NoteCap("phone", true);
        ring.NoteCap("old", false);
        byte[] first = ring.Newest!.Key;
        ring.Rotate();
        Assert.Equal(2u, ring.Newest!.Gen);
        Assert.Equal(first, ring.OwnInUse());
        ring.Acked("phone", 2);
        Assert.Equal(ring.Newest.Key, ring.OwnInUse());
    }

    [Fact]
    public void A_new_key_is_used_7_days_after_it_was_made_whoever_acked()
    {
        var (ring, clock) = NewRing();
        ring.NoteCap("phone", true);
        ring.Rotate();
        clock.Now = T0 + BleKeyRing.SwitchAfter;
        Assert.Equal(ring.Newest!.Key, ring.OwnInUse());
    }

    [Fact]
    public void A_peers_keys_count_only_once_it_acked_one_of_ours()
    {
        var (ring, _) = NewRing();
        ring.Accept("phone", KeyA, 1);
        Assert.Empty(ring.KeysOf("phone"));
        ring.Acked("phone", 1);
        Assert.Equal(new[] { KeyA }, ring.KeysOf("phone"));
    }

    [Fact]
    public void A_peers_new_key_is_current_and_the_old_one_is_tried_for_8_days()
    {
        var (ring, clock) = NewRing();
        ring.Acked("phone", 1);
        ring.Accept("phone", KeyA, 1);
        Assert.False(ring.Accept("phone", KeyA, 1)); // a repeat changes nothing
        clock.Now = T0.AddHours(1);
        Assert.True(ring.Accept("phone", KeyB, 1)); // reinstalled: Gen 1 again still gets through
        Assert.Equal(new[] { KeyB, KeyA }, ring.KeysOf("phone"));
        clock.Now = T0.AddHours(1) + BleKeyRing.PreviousKept;
        Assert.Equal(new[] { KeyB }, ring.KeysOf("phone"));
    }

    [Fact]
    public void The_newest_key_is_sent_until_the_peer_acks_it()
    {
        var (ring, _) = NewRing();
        Assert.True(ring.NeedsSend("phone"));
        ring.Acked("phone", 1);
        Assert.False(ring.NeedsSend("phone"));
        ring.Rotate();
        Assert.True(ring.NeedsSend("phone"));
    }

    [Fact]
    public void A_removed_peer_is_forgotten()
    {
        var (ring, _) = NewRing();
        ring.Acked("phone", 1);
        ring.Accept("phone", KeyA, 1);
        Assert.True(ring.Forget("phone"));
        Assert.Empty(ring.KeysOf("phone"));
        Assert.True(ring.NeedsSend("phone"));
    }

    [Fact]
    public void Only_the_newest_two_of_its_own_keys_are_kept()
    {
        var (ring, _) = NewRing();
        ring.Rotate();
        ring.Rotate();
        Assert.Equal(new uint[] { 2, 3 }, ring.Data.Self.Select(key => key.Gen));
    }

    [Fact]
    public void Its_newest_key_goes_out_as_the_shared_ble_key_payload()
    {
        var (ring, _) = NewRing();
        string payload = BleKeyMessage.SerializeKey(ring.Newest!.Key, ring.Newest.Gen);
        var parsed = BleKeyMessage.ParseKey(payload)!;
        Assert.Equal(ring.Newest.Key, parsed.Bytes);
        Assert.Equal(1u, parsed.Gen);
    }
}
