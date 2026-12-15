namespace ClipLink;

// Where the tray flyout goes: in the corner of the work area next to the
// notification area, as Windows' own flyouts are - bottom right with the
// taskbar at the bottom, top right with it at the top, and at the bottom of
// the side it is on. Screen pixels in, screen pixels out. Plain C# on
// purpose (no WinUI), so ClipLink.Tests can link it in.
internal static class FlyoutPlacement
{
    public readonly record struct Box(int X, int Y, int Width, int Height)
    {
        public int Right => X + Width;
        public int Bottom => Y + Height;
    }

    public enum Edge { Bottom, Top, Left, Right }

    // The gap to the work area's edges, and the size asked for (epx).
    public const double Gap = 12, Width = 380, Height = 560;

    // Which edge the taskbar is on: the side where the work area stops
    // short of the monitor. Bottom when it doesn't (an auto-hidden taskbar).
    public static Edge TaskbarEdge(Box monitor, Box work)
    {
        if (work.Bottom < monitor.Bottom) return Edge.Bottom;
        if (work.Y > monitor.Y) return Edge.Top;
        if (work.X > monitor.X) return Edge.Left;
        if (work.Right < monitor.Right) return Edge.Right;
        return Edge.Bottom;
    }

    // scale: the monitor's pixels per epx. The flyout keeps its width and
    // gets shorter on a screen too small for its height.
    public static Box Place(Box monitor, Box work, double scale)
    {
        int gap = (int)Math.Round(Gap * scale);
        int width = Math.Min((int)Math.Round(Width * scale), Math.Max(1, work.Width - 2 * gap));
        int height = Math.Min((int)Math.Round(Height * scale), Math.Max(1, work.Height - 2 * gap));
        int right = work.Right - gap - width;
        int bottom = work.Bottom - gap - height;
        return TaskbarEdge(monitor, work) switch
        {
            Edge.Top => new Box(right, work.Y + gap, width, height),
            Edge.Left => new Box(work.X + gap, bottom, width, height),
            _ => new Box(right, bottom, width, height),
        };
    }
}
