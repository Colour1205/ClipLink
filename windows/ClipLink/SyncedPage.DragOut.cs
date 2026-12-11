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
    // moves on the whole page (a pen's or a finger's, see below, aren't the
    // container's).
    private DragPress? pressedCard;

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
        AddHandler(PointerReleasedEvent, new PointerEventHandler(Face_PointerReleased), true);
        // (Only the menu: the press itself has to last until the scroller's
        // pan starts, which may come after this, so the pan can be called off.)
        AddHandler(PointerCanceledEvent, new PointerEventHandler((_, _) => menuOnRelease = null), true);
        ListScroller.DirectManipulationStarted += Scroller_DirectManipulationStarted;
        MediaScroller.DirectManipulationStarted += Scroller_DirectManipulationStarted;
    }

    // A pen on a card or a tile drags it, as the mouse does, and so does a
    // finger held on it first (press and hold, then move). The page's
    // scroller (the strip's, for a tile) starts panning with either instead,
    // and takes the pointer from the container: the pan is called off then
    // (DragPress). A finger that moves at once scrolls: that is what a swipe
    // is for.
    private void Scroller_DirectManipulationStarted(object? sender, object e)
    {
        if (pressedCard is { } press && !press.TakesPan()) EndPress();
    }

    // The press became a drag or a scroll, or was called off: it no longer
    // opens the card's menu as it lets go either (SyncedPage.CardMenu.cs).
    private void EndPress()
    {
        pressedCard = null;
        menuOnRelease = null;
    }

    private void Face_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        bool pending = pressedCard != null;
        pressedCard = null;
        ShowMenuOnRelease(pending);
    }

    private void Face_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        EndPress();
        if (!e.GetCurrentPoint(ListContent).Properties.IsLeftButtonPressed) return;
        // A card's buttons (and the stack's handle, which isn't in the card) don't drag.
        for (var at = e.OriginalSource as DependencyObject; at != null && at != ListContent; at = VisualTreeHelper.GetParent(at))
        {
            if (at is ButtonBase) return;
            if (IsDragFace(at))
            {
                pressedCard = DragPress.Of((UIElement)at, e, ListContent);
                return;
            }
        }
    }

    private async void Face_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (pressedCard is not { } press) return;
        // One at a time: an earlier one may still be waiting for its file.
        if (dragging)
        {
            EndPress();
            return;
        }
        var point = e.GetCurrentPoint(ListContent);
        if (!point.Properties.IsLeftButtonPressed)
        {
            EndPress();
            return;
        }
        if (!press.HasMovedTo(point.Position)) return;
        EndPress();
        // A finger moving at once is scrolling, where the scroller didn't
        // take it (across the page's list, say).
        if (!press.Drags) return;
        // A pen's or a held finger's scroller may not have started panning
        // yet (it waits for a longer move than a drag does): called off now,
        // or it would start under the drag, take the pointer and end it
        // with nothing dropped. (Nothing to call off is fine.)
        if (press.Pointer != DragStart.Pointer.Mouse) press.Source.CancelDirectManipulations();
        // Until the drag is over (dropped, or never started): letting go
        // meanwhile is not a click on the card.
        dragging = dragReleaseUnseen = true;
        try
        {
            await press.Source.StartDragAsync(e.GetCurrentPoint(press.Source));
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
        EndPress();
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
