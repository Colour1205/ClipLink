namespace ClipLink;

// Tells a single left click on the tray icon from a double click. Windows
// reports a double click as up, double-click, up: the first up only counts as
// a single click once the double-click time has passed with no second click,
// and the up that ends a double click counts as nothing. Plain C# on purpose
// (no WinUI), so ClipLink.Tests can link it in: the caller owns the clock and
// the timer.
internal sealed class TrayClickGate(long doubleClickMs)
{
    public enum Click { None, Single, Double }

    private long? singleDueAt;
    private long swallowUpUntil = long.MinValue;

    // A left button let go at nowMs. Returns when the single click falls due
    // (the caller asks Due then), or null when this up ends a double click.
    public long? Up(long nowMs)
    {
        if (nowMs <= swallowUpUntil)
        {
            swallowUpUntil = long.MinValue;
            return null;
        }
        singleDueAt = nowMs + doubleClickMs;
        return singleDueAt;
    }

    private long lastDoubleAt = long.MinValue;

    // The second click: the single click waiting is dropped. None for the
    // same double click reported again (the icon reports it twice: as a left
    // double click and as a double click).
    public Click DoubleClick(long nowMs)
    {
        if (lastDoubleAt != long.MinValue && nowMs - lastDoubleAt < doubleClickMs) return Click.None;
        lastDoubleAt = nowMs;
        singleDueAt = null;
        // (Bounded: a double click whose up never comes mustn't eat the next click.)
        swallowUpUntil = nowMs + doubleClickMs;
        return Click.Double;
    }

    // Single once the wait is over and no double click came; None otherwise.
    public Click Due(long nowMs)
    {
        if (singleDueAt is not long due || nowMs < due) return Click.None;
        singleDueAt = null;
        return Click.Single;
    }
}
