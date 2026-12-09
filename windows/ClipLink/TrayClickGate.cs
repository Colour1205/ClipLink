namespace ClipLink;

// Tells a single left click on the tray icon from a double click. Windows
// reports a double click as up, double-click, up. The first up is a single
// click at once (the flyout opens with no wait), the double click follows
// it, and the up that ends a double click counts as nothing. Plain C# on
// purpose (no WinUI), so ClipLink.Tests can link it in: the caller owns the
// clock.
internal sealed class TrayClickGate(long doubleClickMs)
{
    public enum Click { None, Single, Double }

    private long swallowUpUntil = long.MinValue;
    private long lastDoubleAt = long.MinValue;

    // A left button let go at nowMs: Single, or None when this up ends a
    // double click.
    public Click Up(long nowMs)
    {
        if (nowMs <= swallowUpUntil)
        {
            swallowUpUntil = long.MinValue;
            return Click.None;
        }
        return Click.Single;
    }

    // The second click. None for the same double click reported again (the
    // icon reports it twice: as a left double click and as a double click).
    public Click DoubleClick(long nowMs)
    {
        if (lastDoubleAt != long.MinValue && nowMs - lastDoubleAt < doubleClickMs) return Click.None;
        lastDoubleAt = nowMs;
        // (Bounded: a double click whose up never comes mustn't eat the next click.)
        swallowUpUntil = nowMs + doubleClickMs;
        return Click.Double;
    }
}
