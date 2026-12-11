using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Windows.Foundation;

namespace ClipLink;

// A press on an item that may be dragged out of a scroller: which item,
// where (in the coordinates of what heard it), by what, and when. A pen or a
// finger pans the scroller as soon as it moves, and the scroller takes the
// pointer: the drag never sees the move. TakesPan says whether the pan is
// called off for the drag (DragStart.Drags: a pen always, a finger once it
// has rested on the item).
internal readonly record struct DragPress(UIElement Source, Point At, DragStart.Pointer Pointer, long PressedAt)
{
    public static DragPress Of(UIElement source, PointerRoutedEventArgs e, UIElement heardOn) =>
        new(source, e.GetCurrentPoint(heardOn).Position, KindOf(e.Pointer.PointerDeviceType), Environment.TickCount64);

    private static DragStart.Pointer KindOf(PointerDeviceType type) => type switch
    {
        PointerDeviceType.Pen => DragStart.Pointer.Pen,
        PointerDeviceType.Touch => DragStart.Pointer.Touch,
        _ => DragStart.Pointer.Mouse,
    };

    // Whether it drags, moving now.
    public bool Drags => DragStart.Drags(Pointer, TimeSpan.FromMilliseconds(Environment.TickCount64 - PressedAt));

    // Its scroller has started panning: called off, and true, when it
    // drags instead.
    public bool TakesPan()
    {
        if (!Drags) return false;
        Source.CancelDirectManipulations();
        return true;
    }

    public bool HasMovedTo(Point to) => DragStart.HasMoved(At.X, At.Y, to.X, to.Y);
}
