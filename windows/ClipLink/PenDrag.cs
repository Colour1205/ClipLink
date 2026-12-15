using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// A pen on something that drags (CanDrag) in a scroller that pans its way -
// the tray flyout's tiles, in their strip - drags it, as the mouse does. The
// scroller starts panning with the pen as soon as it moves instead, and takes
// the pointer: the drag Windows would have started never does. So the
// panning is called off, and the drag started here, once the pen has moved
// far enough. A finger still pans: that is what it is for.
internal sealed class PenDrag
{
    private readonly UIElement root;
    private readonly Func<DependencyObject, UIElement?> sourceOf;
    // The pen's press on a source, where it was; Taken once its scroller
    // panned (it is this class's to start then).
    private (UIElement Source, Windows.Foundation.Point At, bool Taken)? pressed;

    // root: where the pen is heard (the window's content). sourceOf: the
    // source an element is (part of), or null.
    public PenDrag(UIElement root, Func<DependencyObject, UIElement?> sourceOf, params ScrollViewer[] scrollers)
    {
        this.root = root;
        this.sourceOf = sourceOf;
        // (Handled ones too: the source handles the press.)
        root.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(Root_PointerPressed), true);
        root.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler(Root_PointerMoved), true);
        root.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => pressed = null), true);
        foreach (var scroller in scrollers) scroller.DirectManipulationStarted += Scroller_DirectManipulationStarted;
    }

    private void Root_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        pressed = null;
        if (e.Pointer.PointerDeviceType != PointerDeviceType.Pen) return;
        var point = e.GetCurrentPoint(root);
        if (!point.Properties.IsLeftButtonPressed) return;
        for (var at = e.OriginalSource as DependencyObject; at != null && at != root; at = VisualTreeHelper.GetParent(at))
        {
            if (sourceOf(at) is { CanDrag: true } source)
            {
                pressed = (source, point.Position, false);
                return;
            }
        }
    }

    private void Scroller_DirectManipulationStarted(object? sender, object e)
    {
        if (pressed is not var (source, at, _)) return;
        source.CancelDirectManipulations();
        pressed = (source, at, true);
    }

    private async void Root_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (pressed is not (var source, var from, true)) return;
        var point = e.GetCurrentPoint(root);
        if (!point.Properties.IsLeftButtonPressed)
        {
            pressed = null;
            return;
        }
        if (!DragStart.HasMoved(from.X, from.Y, point.Position.X, point.Position.Y)) return;
        pressed = null;
        try
        {
            // (Its DragStarting fills the drag, as for one Windows starts.)
            await source.StartDragAsync(e.GetCurrentPoint(source));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't start dragging an item: {ex.Message}");
        }
    }
}
