using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// A pen or a finger on something that drags (CanDrag) in a scroller - the
// tray flyout's tiles in their strip, its clips in the list - drags it, as
// the mouse does: a pen at once, a finger after resting on it (press and
// hold, then move; see DragPress). The scroller starts panning as soon as
// either moves instead, and takes the pointer: the drag Windows would have
// started never does. So the panning is called off, and the drag started
// here, once the pointer has moved far enough. A finger that moves at once
// still pans: that is what a swipe is for. The mouse is left to Windows.
internal sealed class ScrollerDrag
{
    private readonly UIElement root;
    private readonly Func<DependencyObject, UIElement?> sourceOf;
    // The press on a source; Taken once its scroller's pan was called off
    // for it (the drag is this class's to start then).
    private (DragPress Press, bool Taken)? pressed;

    // root: where the pointer is heard (the window's content). sourceOf: the
    // source an element is (part of), or null.
    public ScrollerDrag(UIElement root, Func<DependencyObject, UIElement?> sourceOf, params ScrollViewer[] scrollers)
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
        if (e.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse) return;
        if (!e.GetCurrentPoint(root).Properties.IsLeftButtonPressed) return;
        for (var at = e.OriginalSource as DependencyObject; at != null && at != root; at = VisualTreeHelper.GetParent(at))
        {
            if (sourceOf(at) is { CanDrag: true } source)
            {
                pressed = (DragPress.Of(source, e, root), false);
                return;
            }
        }
    }

    // A finger that didn't rest first: the pan goes on, and it is no drag.
    private void Scroller_DirectManipulationStarted(object? sender, object e)
    {
        if (pressed is not var (press, _)) return;
        pressed = press.TakesPan() ? (press, true) : null;
    }

    private async void Root_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (pressed is not (var press, true)) return;
        var point = e.GetCurrentPoint(root);
        if (!point.Properties.IsLeftButtonPressed)
        {
            pressed = null;
            return;
        }
        if (!press.HasMovedTo(point.Position)) return;
        pressed = null;
        try
        {
            // (Its DragStarting fills the drag, as for one Windows starts.)
            await press.Source.StartDragAsync(e.GetCurrentPoint(press.Source));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't start dragging an item: {ex.Message}");
        }
    }
}
