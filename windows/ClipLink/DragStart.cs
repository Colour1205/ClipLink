namespace ClipLink;

// When a press becomes a drag: once the pointer, still down, has gone this
// far from where it was pressed, either way. (No WinUI here: it is tested.)
internal static class DragStart
{
    // In view pixels (DIPs).
    public const double Distance = 6;

    // A finger has to rest on an item this long before moving to drag it, as
    // in Windows' own lists (press and hold, then move): without the rest, a
    // finger moving on an item scrolls - that is what a swipe is for. A
    // mouse or a pen drags at once.
    public static readonly TimeSpan TouchHold = TimeSpan.FromMilliseconds(500);

    public enum Pointer { Mouse, Pen, Touch }

    public static bool HasMoved(double fromX, double fromY, double toX, double toY) =>
        Math.Abs(toX - fromX) >= Distance || Math.Abs(toY - fromY) >= Distance;

    // Whether a press that starts moving after heldStill drags its item
    // (rather than the scroller under it panning, for a pen or a finger).
    public static bool Drags(Pointer pointer, TimeSpan heldStill) =>
        pointer != Pointer.Touch || heldStill >= TouchHold;
}
