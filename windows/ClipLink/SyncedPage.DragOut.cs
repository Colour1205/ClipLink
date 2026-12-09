using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// Synced: dragging an item out of ClipLink, into another app or a folder.
// Drag and drop only - never the clipboard.
public sealed partial class SyncedPage
{
    // A card or a tile - or the picture or file in the full view - dragged
    // into another app or a folder carries the item itself (ItemDrag).
    // A press on a card's or a tile's face, where it was: moved far enough
    // with the button still down, it is dragged. Started here, by
    // StartDragAsync, rather than by the face's own CanDrag, which never sees
    // the move: the list's container (a tile's button) takes the pointer when
    // it is pressed. The press is heard on the content of the scroller, the
    // moves on the whole page (a pen's, see below, aren't the container's).
    private (FrameworkElement Face, Windows.Foundation.Point At, bool Pen)? pressedCard;

    // What a drag starts from: a card's face (CardFace in the card templates)
    // or a tile's (TileFace in MediaTile), which carries its card in Tag (the
    // list's containers have no DataContext).
    private static bool IsDragFace(DependencyObject at) =>
        at is FrameworkElement { Name: "CardFace" or "TileFace" } face && CardOf(face) != null;

    private void AttachDragOut()
    {
        // (Handled ones too: the card's container and a tile's button handle the press.)
        ListContent.AddHandler(PointerPressedEvent, new PointerEventHandler(Face_PointerPressed), true);
        AddHandler(PointerMovedEvent, new PointerEventHandler(Face_PointerMoved), true);
        AddHandler(PointerReleasedEvent, new PointerEventHandler((_, _) => pressedCard = null), true);
        ListScroller.DirectManipulationStarted += Scroller_DirectManipulationStarted;
        MediaScroller.DirectManipulationStarted += Scroller_DirectManipulationStarted;
    }

    // A pen on a card or a tile drags it, as the mouse does. The page's
    // scroller (the strip's, for a tile) starts panning with it instead, and
    // takes the pointer from the container: its moves go on to wherever it
    // is. A finger still scrolls: that is what it is for.
    private void Scroller_DirectManipulationStarted(object? sender, object e)
    {
        if (pressedCard is (var face, _, true)) face.CancelDirectManipulations();
    }

    private void Face_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        pressedCard = null;
        var point = e.GetCurrentPoint(ListContent);
        if (!point.Properties.IsLeftButtonPressed) return;
        // A card's buttons (and the stack's handle, which isn't in the card) don't drag.
        for (var at = e.OriginalSource as DependencyObject; at != null && at != ListContent; at = VisualTreeHelper.GetParent(at))
        {
            if (at is ButtonBase) return;
            if (IsDragFace(at))
            {
                pressedCard = ((FrameworkElement)at, point.Position, e.Pointer.PointerDeviceType == PointerDeviceType.Pen);
                return;
            }
        }
    }

    private async void Face_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (pressedCard is not var (card, from, _)) return;
        // One at a time: an earlier one may still be waiting for its file.
        if (dragging)
        {
            pressedCard = null;
            return;
        }
        var point = e.GetCurrentPoint(ListContent);
        if (!point.Properties.IsLeftButtonPressed)
        {
            pressedCard = null;
            return;
        }
        if (!DragStart.HasMoved(from.X, from.Y, point.Position.X, point.Position.Y)) return;
        pressedCard = null;
        // Until the drag is over (dropped, or never started): letting go
        // meanwhile is not a click on the card.
        dragging = dragReleaseUnseen = true;
        try
        {
            await card.StartDragAsync(e.GetCurrentPoint(card));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't start dragging an item: {ex.Message}");
        }
        finally
        {
            dragging = dragReleaseUnseen = draggingOut = false;
            ActionClicked();
        }
    }

    private bool dragging, dragReleaseUnseen;

    private void Card_DragStarting(UIElement sender, DragStartingEventArgs args)
    {
        pressedCard = null;
        ActionClicked();
        StartDrag(CardOf(sender), args);
    }

    private void Detail_DragStarting(UIElement sender, DragStartingEventArgs args) => StartDrag(detail, args);

    // Let go over another app: that is not a click on the card.
    private void Item_DropCompleted(UIElement sender, DropCompletedEventArgs args)
    {
        draggingOut = false;
        ActionClicked();
    }

    // An item of ours is being dragged: let go over this page, it is not
    // something new to send.
    private bool draggingOut;

    // The first drag of a big file waits for its copy out of ClipLink's
    // store: one let go of meanwhile (mouse, pen or finger) isn't dragged -
    // it would drop wherever the pointer had got to. The copy is kept for
    // the next drag (see ItemDrag).
    private bool releasedWhileStarting;

    private async void StartDrag(HistoryCard? card, DragStartingEventArgs args)
    {
        draggingOut = true;
        releasedWhileStarting = false;
        bool started = await ItemDrag.FillAsync(host, card, args, () => releasedWhileStarting,
            () => App.MainAppWindow.ToastError("Drag it again", "It's ready now."));
        if (!started) draggingOut = false;
    }
}
