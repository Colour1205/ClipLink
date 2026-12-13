using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// The BLE fallback's timing rules (design section 1): when a device becomes a
// candidate, how failures back off, when the scanner runs, and how often an
// address is tried.
public class BleFallbackRulesTests
{
    private static readonly DateTime T0 = new(2026, 12, 12, 9, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);

    [Fact]
    public void A_device_is_due_20_s_after_the_engine_started()
    {
        var clock = new BleFallbackClock(T0);
        Assert.False(clock.IsDue("a", At(19.9)));
        Assert.True(clock.IsDue("a", At(20)));
    }

    [Fact]
    public void A_connected_device_is_never_due_and_the_count_restarts_at_its_disconnect()
    {
        var clock = new BleFallbackClock(T0);
        clock.Connected("a");
        Assert.False(clock.IsDue("a", At(100)));
        clock.Disconnected("a", At(100));
        Assert.False(clock.IsDue("a", At(119)));
        Assert.True(clock.IsDue("a", At(120)));
    }

    [Fact]
    public void A_failed_ip_dial_starts_the_count_only_when_it_isnt_running()
    {
        var clock = new BleFallbackClock(T0);
        clock.Connected("a");
        clock.IpFailed("a", At(50)); // still connected: nothing
        Assert.False(clock.IsDue("a", At(80)));
        clock.Disconnected("a", At(60));
        clock.IpFailed("a", At(70)); // already counting from 60
        Assert.True(clock.IsDue("a", At(80)));
    }

    [Fact]
    public void Ip_dying_within_60_s_of_a_ble_close_makes_ble_due_at_once()
    {
        var clock = new BleFallbackClock(T0);
        clock.Connected("a");
        clock.BleClosed("a", At(10));
        clock.Disconnected("a", At(70));
        Assert.True(clock.IsDue("a", At(70)));

        clock.Connected("a");
        clock.Disconnected("a", At(200)); // the BLE close is long past
        Assert.False(clock.IsDue("a", At(200)));
    }

    [Fact]
    public void The_wait_can_be_shortened_for_tests()
    {
        var clock = new BleFallbackClock(T0, TimeSpan.FromSeconds(1));
        Assert.True(clock.IsDue("a", At(1)));
    }

    [Fact]
    public void Three_failures_wait_a_minute_and_the_next_three_five()
    {
        var backoff = new BleBackoff();
        backoff.Failed("a", At(0));
        backoff.Failed("a", At(1));
        Assert.False(backoff.IsWaiting("a", At(1)));
        backoff.Failed("a", At(2));
        Assert.True(backoff.IsWaiting("a", At(61)));
        Assert.False(backoff.IsWaiting("a", At(62)));

        for (int i = 0; i < 3; i++) backoff.Failed("a", At(70));
        Assert.True(backoff.IsWaiting("a", At(70 + 299)));
        Assert.False(backoff.IsWaiting("a", At(70 + 300)));
        Assert.False(backoff.IsWaiting("b", At(70)));
    }

    [Fact]
    public void A_link_that_works_clears_the_backoff()
    {
        var backoff = new BleBackoff();
        for (int i = 0; i < 3; i++) backoff.Failed("a", At(0));
        backoff.Succeeded("a");
        Assert.False(backoff.IsWaiting("a", At(1)));
        backoff.Failed("a", At(2));
        backoff.Failed("a", At(2));
        Assert.False(backoff.IsWaiting("a", At(2)));
        backoff.Failed("a", At(2));
        Assert.True(backoff.IsWaiting("a", At(61))); // the first wait again, not five minutes
        Assert.False(backoff.IsWaiting("a", At(62)));
    }

    [Fact]
    public void The_scan_runs_only_with_candidates()
    {
        var duty = new ScanDuty();
        Assert.False(duty.ShouldScan(false, At(0)));
        Assert.True(duty.ShouldScan(true, At(0)));
        Assert.False(duty.ShouldScan(false, At(1)));
    }

    [Fact]
    public void The_scan_runs_30_min_then_10_s_a_minute()
    {
        var duty = new ScanDuty();
        Assert.True(duty.ShouldScan(true, At(0)));
        Assert.True(duty.ShouldScan(true, At(30 * 60 - 1)));
        Assert.True(duty.ShouldScan(true, At(30 * 60)));
        Assert.True(duty.ShouldScan(true, At(30 * 60 + 9.9)));
        Assert.False(duty.ShouldScan(true, At(30 * 60 + 10)));
        Assert.False(duty.ShouldScan(true, At(30 * 60 + 59)));
        Assert.True(duty.ShouldScan(true, At(31 * 60 + 5)));
    }

    [Fact]
    public void A_hit_or_a_fresh_candidate_starts_the_continuous_stretch_again()
    {
        var duty = new ScanDuty();
        duty.ShouldScan(true, At(0));
        duty.Hit(At(40 * 60));
        Assert.True(duty.ShouldScan(true, At(40 * 60 + 30)));
        Assert.True(duty.ShouldScan(true, At(69 * 60)));

        duty.ShouldScan(false, At(80 * 60));
        Assert.True(duty.ShouldScan(true, At(80 * 60 + 30)));
    }

    [Fact]
    public void An_address_is_tried_once_per_two_minutes()
    {
        var cooldown = new AddressCooldown();
        Assert.True(cooldown.TryUse(1, At(0)));
        Assert.False(cooldown.TryUse(1, At(119)));
        Assert.True(cooldown.TryUse(2, At(1)));
        Assert.True(cooldown.TryUse(1, At(120)));
    }

    [Fact]
    public void A_skipped_address_cools_down_for_two_minutes()
    {
        var cooldown = new AddressCooldown();
        cooldown.Skip(7, At(0));
        Assert.True(cooldown.IsCooling(7, At(119)));
        Assert.False(cooldown.IsCooling(7, At(120)));
        Assert.False(cooldown.IsCooling(8, At(0)));
    }
}
