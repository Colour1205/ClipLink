namespace ClipboardDaemon.Ble;

// When the scanner runs (design section 1): only while a candidate exists;
// for the first Continuous after candidates appear, all the time; after that
// Window out of every Period, until an advert hits, which starts the
// continuous stretch again. Not thread-safe: the BLE loop owns it.
public sealed class ScanDuty
{
    public static readonly TimeSpan Continuous = TimeSpan.FromMinutes(30);
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(10);
    public static readonly TimeSpan Period = TimeSpan.FromMinutes(1);

    private DateTime? since;

    public bool ShouldScan(bool haveCandidates, DateTime now)
    {
        if (!haveCandidates)
        {
            since = null;
            return false;
        }
        since ??= now;
        TimeSpan elapsed = now - since.Value;
        if (elapsed < Continuous) return true;
        long intoPeriod = (elapsed - Continuous).Ticks % Period.Ticks;
        return intoPeriod < Window.Ticks;
    }

    // An advert of a candidate was seen.
    public void Hit(DateTime now)
    {
        if (since != null) since = now;
    }
}
