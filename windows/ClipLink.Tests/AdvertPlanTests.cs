using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// What the Windows GATT advert does next (AdvertPlan): a new token restarts
// it, Aborted counts as on air but is started again after a minute with no
// central, and only a stopped advert starts again.
public class AdvertPlanTests
{
    private static readonly byte[] TokenA = [1, 2, 3, 4, 5, 6];
    private static readonly byte[] TokenB = [9, 8, 7, 6, 5, 4];

    private static AdvertPlan StartedWith(byte[] token)
    {
        var plan = new AdvertPlan();
        Assert.Equal(AdvertStep.Start, plan.Next(token, AdvertState.Idle));
        plan.Started(token);
        return plan;
    }

    [Fact]
    public void A_wanted_token_starts_an_idle_advert()
    {
        Assert.Equal(AdvertStep.Start, new AdvertPlan().Next(TokenA, AdvertState.Idle));
    }

    [Fact]
    public void A_running_advert_with_the_same_token_is_left_alone()
    {
        var plan = StartedWith(TokenA);
        Assert.Equal(AdvertStep.None, plan.Next([.. TokenA], AdvertState.Running));
    }

    [Fact]
    public void A_new_token_restarts_the_advert()
    {
        var plan = StartedWith(TokenA);
        Assert.Equal(AdvertStep.Restart, plan.Next(TokenB, AdvertState.Running));
        plan.Stopped();
        plan.Started(TokenB);
        Assert.Equal(AdvertStep.None, plan.Next(TokenB, AdvertState.Running));
    }

    [Fact]
    public void An_advert_the_platform_stopped_starts_again()
    {
        var plan = StartedWith(TokenA);
        Assert.Equal(AdvertStep.Start, plan.Next(TokenA, AdvertState.Stopped));
    }

    [Fact]
    public void No_token_stops_a_running_advert_and_nothing_else()
    {
        var plan = StartedWith(TokenA);
        Assert.Equal(AdvertStep.Stop, plan.Next(null, AdvertState.Running));
        plan.Stopped();
        Assert.Equal(AdvertStep.None, plan.Next(null, AdvertState.Stopped));
        Assert.Equal(AdvertStep.None, plan.Next(null, AdvertState.Idle));
    }

    [Fact]
    public void A_running_advert_this_plan_did_not_start_is_restarted_with_the_token()
    {
        Assert.Equal(AdvertStep.Restart, new AdvertPlan().Next(TokenA, AdvertState.Running));
    }

    private sealed class Clock
    {
        public DateTime Now = new(2026, 12, 14, 9, 0, 0, DateTimeKind.Utc);
    }

    private static (AdvertPlan, Clock) TimedStartedWith(byte[] token)
    {
        var clock = new Clock();
        var plan = new AdvertPlan(() => clock.Now);
        plan.Started(token);
        return (plan, clock);
    }

    [Fact]
    public void An_aborted_advert_is_on_air_at_first()
    {
        var (plan, clock) = TimedStartedWith(TokenA);
        clock.Now += AdvertPlan.Recheck - TimeSpan.FromSeconds(1);
        Assert.Equal(AdvertStep.None, plan.Next(TokenA, AdvertState.Unconfirmed));
        Assert.Equal(AdvertStep.Stop, plan.Next(null, AdvertState.Unconfirmed));
    }

    [Fact]
    public void An_aborted_advert_with_no_central_restarts_after_a_minute()
    {
        var (plan, clock) = TimedStartedWith(TokenA);
        clock.Now += AdvertPlan.Recheck;
        Assert.Equal(AdvertStep.Restart, plan.Next(TokenA, AdvertState.Unconfirmed));
        plan.Stopped();
        plan.Started(TokenA);
        Assert.Equal(AdvertStep.None, plan.Next(TokenA, AdvertState.Unconfirmed));
    }

    [Fact]
    public void An_aborted_advert_with_a_central_is_left_alone()
    {
        var (plan, clock) = TimedStartedWith(TokenA);
        clock.Now += AdvertPlan.Recheck * 5;
        Assert.Equal(AdvertStep.None, plan.Next(TokenA, AdvertState.Unconfirmed, hasCentral: true));
    }

    [Fact]
    public void A_started_advert_is_never_rechecked()
    {
        var (plan, clock) = TimedStartedWith(TokenA);
        clock.Now += AdvertPlan.Recheck * 5;
        Assert.Equal(AdvertStep.None, plan.Next(TokenA, AdvertState.Running));
    }

    [Fact]
    public void A_reset_restarts_an_advert_that_still_reads_aborted()
    {
        var (plan, _) = TimedStartedWith(TokenA);
        plan.Stopped(); // radio on, or resume
        Assert.Equal(AdvertStep.Restart, plan.Next(TokenA, AdvertState.Unconfirmed, hasCentral: true));
    }
}
