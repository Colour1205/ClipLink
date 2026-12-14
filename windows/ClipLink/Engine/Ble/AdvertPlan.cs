namespace ClipboardDaemon.Ble;

// The advert as the platform reports it. With service data set Windows says
// Aborted while the advert is on air, so Aborted is Unconfirmed: on air, but
// it can't be told from an advert the radio really lost.
public enum AdvertState
{
    Idle,        // made, never started
    Running,     // Started, StartedWithoutAllAdvertisementData
    Unconfirmed, // Aborted
    Stopped,     // Stopped, StoppedWithError
}

public enum AdvertStep
{
    None,
    Start,
    Restart, // stop, then start with the new token
    Stop,
}

// What a GATT advert needs next so the token on air is the one wanted
// (docs/ble-v2-plan.md, section 2). A status alone never counts as a
// failure; only a start that throws does, and the caller handles that.
// An Unconfirmed advert with no central is started again every Recheck, so
// one the radio lost comes back well before the next salt. One plan per GATT
// service provider. Not thread-safe.
public sealed class AdvertPlan
{
    public static readonly TimeSpan Recheck = TimeSpan.FromSeconds(60);

    private readonly Func<DateTime> clock;
    private byte[]? onAir;
    private DateTime startedAt;

    public AdvertPlan(Func<DateTime>? clock = null) => this.clock = clock ?? (() => DateTime.UtcNow);

    // wanted: the token to advertise, null for no advert.
    public AdvertStep Next(byte[]? wanted, AdvertState state, bool hasCentral = false)
    {
        bool onAirNow = state is AdvertState.Running or AdvertState.Unconfirmed;
        if (wanted == null) return onAirNow ? AdvertStep.Stop : AdvertStep.None;
        if (!onAirNow) return AdvertStep.Start;
        if (onAir == null || !onAir.AsSpan().SequenceEqual(wanted)) return AdvertStep.Restart;
        return state == AdvertState.Unconfirmed && !hasCentral && clock() - startedAt >= Recheck
            ? AdvertStep.Restart
            : AdvertStep.None;
    }

    public void Started(byte[] token)
    {
        onAir = token;
        startedAt = clock();
    }

    // Also for an event known to kill the advert (radio on, resume): the
    // next Next restarts it.
    public void Stopped() => onAir = null;
}
