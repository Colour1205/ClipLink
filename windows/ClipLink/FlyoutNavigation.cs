namespace ClipLink;

// Arrow keys in the tray flyout. Its items are the Files & media strip's
// tiles, then the clips, numbered in that order. Left and Right go along the
// strip; Up and Down along the clips, and Down from the strip to the first
// clip, Up from the first clip back to the strip. Plain C# on purpose (no
// WinUI), so ClipLink.Tests can link it in.
internal static class FlyoutNavigation
{
    public enum Arrow { Left, Right, Up, Down }

    // Where the arrow goes from index, or null if nowhere.
    public static int? Next(int tiles, int clips, int index, Arrow arrow, int lastTile = 0)
    {
        if (index < 0 || index >= tiles + clips) return tiles + clips > 0 ? 0 : null;
        bool onTile = index < tiles;
        return (onTile, arrow) switch
        {
            (true, Arrow.Left) => index > 0 ? index - 1 : null,
            (true, Arrow.Right) => index + 1 < tiles ? index + 1 : null,
            (true, Arrow.Down) => clips > 0 ? tiles : null,
            (true, Arrow.Up) => null,
            (false, Arrow.Up) => index > tiles ? index - 1 : tiles > 0 ? Math.Clamp(lastTile, 0, tiles - 1) : null,
            (false, Arrow.Down) => index + 1 < tiles + clips ? index + 1 : null,
            _ => null,
        };
    }
}
