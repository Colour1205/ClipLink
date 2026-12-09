namespace ClipLink;

// When a press becomes a drag: once the pointer, still down, has gone this
// far from where it was pressed, either way. (No WinUI here: it is tested.)
internal static class DragStart
{
    // In view pixels (DIPs).
    public const double Distance = 6;

    public static bool HasMoved(double fromX, double fromY, double toX, double toY) =>
        Math.Abs(toX - fromX) >= Distance || Math.Abs(toY - fromY) >= Distance;
}
