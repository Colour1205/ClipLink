using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;
using Windows.UI.Core;

namespace ClipLink;

// The tray flyout's tiles and clips. A click copies (as the Synced page's
// Copy does) and marks it as the clipboard's item; a double click opens it in
// the window as well; dragged out it carries the item (ItemDrag). Keys:
// arrows move (FlyoutNavigation), Enter copies, Ctrl+Enter or Shift+Enter
// opens in the window, Delete deletes.
public sealed partial class TrayFlyout
{
    // ---- pointer ---------------------------------------------------------------

    private void Item_Tapped(object sender, TappedRoutedEventArgs e)
    {
        // A click on the row's own buttons is theirs.
        if (IsOnButton(e.OriginalSource as DependencyObject, sender as DependencyObject)) return;
        if (sender is FlyoutItem { Card: { } card } item)
        {
            item.Focus(FocusState.Pointer);
            Copy(card, item);
        }
    }

    private void Item_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (IsOnButton(e.OriginalSource as DependencyObject, sender as DependencyObject)) return;
        if (sender is FlyoutItem { Card: { } card }) OpenInApp(card);
    }

    // A screen reader's (UI Automation's) Invoke.
    private void Item_Invoked(FlyoutItem sender, object? args)
    {
        if (sender.Card is { } card) Copy(card, sender);
    }

    private static bool IsOnButton(DependencyObject? at, DependencyObject? item)
    {
        for (; at != null && at != item; at = VisualTreeHelper.GetParent(at))
        {
            if (at is ButtonBase) return true;
        }
        return false;
    }

    private void Copy_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: HistoryCard card } button) Copy(card, button);
    }

    private async void Delete_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is HistoryCard card) await ItemActions.DeleteAsync(host, card, this);
    }

    private void Items_ElementClearing(ItemsRepeater sender, ItemsRepeaterElementClearingEventArgs args) =>
        (args.Element as FlyoutItem)?.Reset();

    // ---- what they do ------------------------------------------------------------

    // from: the row, tile or button it was copied with. Not while it is
    // still arriving: there is nothing to copy yet.
    private void Copy(HistoryCard card, UIElement from)
    {
        if (card.IsReceiving || !card.CanCopy) return;
        if (!ItemActions.Copy(host, card, this)) return;
        Console.WriteLine($"[flyout] copied an item ({card.KindText})");
        ShowCopied(from);
    }

    private void OpenInApp(HistoryCard card)
    {
        if (card.IsReceiving) return;
        Hide();
        App.MainAppWindow.ShowItem(card);
    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? copiedTimer;

    // "Copied", for a moment (and said to a screen reader).
    private void ShowCopied(UIElement from)
    {
        CopiedPill.Opacity = 1;
        // (Said by what was clicked: the pill itself is hidden from screen
        // readers, or they would find "Copied" there all the time.)
        (FrameworkElementAutomationPeer.FromElement(from) ?? FrameworkElementAutomationPeer.CreatePeerForElement(from))
            ?.RaiseNotificationEvent(AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.ImportantMostRecent, "Copied", "copied");
        copiedTimer ??= DispatcherQueue.CreateTimer();
        copiedTimer.Stop();
        copiedTimer.Interval = TimeSpan.FromMilliseconds(1200);
        copiedTimer.IsRepeating = false;
        copiedTimer.Tick -= HideCopied;
        copiedTimer.Tick += HideCopied;
        copiedTimer.Start();
    }

    private void HideCopied(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        CopiedPill.Opacity = 0;
    }

    // ---- keys ----------------------------------------------------------------------

    private int lastTile;

    private async void Item_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (sender is not FlyoutItem { Card: { } card } item) return;
        switch (e.Key)
        {
            case VirtualKey.Enter:
                e.Handled = true;
                if (IsDown(VirtualKey.Control) || IsDown(VirtualKey.Shift)) OpenInApp(card);
                else Copy(card, item);
                break;
            case VirtualKey.Delete:
                e.Handled = true;
                int index = IndexOf(card);
                if (await ItemActions.DeleteAsync(host, card, this)) focusAfterDelete = (card, index);
                break;
            case VirtualKey.Left or VirtualKey.Right or VirtualKey.Up or VirtualKey.Down:
                e.Handled = true;
                Move(card, e.Key);
                break;
        }
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private void Move(HistoryCard from, VirtualKey key)
    {
        int index = IndexOf(from);
        if (index >= 0 && index < host.Media.Count) lastTile = index;
        var arrow = key switch
        {
            VirtualKey.Left => FlyoutNavigation.Arrow.Left,
            VirtualKey.Right => FlyoutNavigation.Arrow.Right,
            VirtualKey.Up => FlyoutNavigation.Arrow.Up,
            _ => FlyoutNavigation.Arrow.Down,
        };
        if (FlyoutNavigation.Next(host.Media.Count, host.History.Count, index, arrow, lastTile) is int next) FocusItem(next, FocusState.Keyboard);
    }

    private int IndexOf(HistoryCard card)
    {
        int tile = host.Media.IndexOf(card);
        if (tile >= 0) return tile;
        int clip = host.History.IndexOf(card);
        return clip < 0 ? -1 : host.Media.Count + clip;
    }

    private void FocusItem(int index, FocusState how)
    {
        bool tile = index < host.Media.Count;
        var element = tile ? Tiles.GetOrCreateElement(index) : Clips.GetOrCreateElement(index - host.Media.Count);
        element.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
        (element as Control)?.Focus(how);
    }

    // Deleted with the Delete key: once the history no longer has it, the
    // keyboard is on the item that took its place.
    private (HistoryCard Card, int Index)? focusAfterDelete;

    private void FollowDelete()
    {
        if (focusAfterDelete is not var (card, index) || IndexOf(card) >= 0) return;
        focusAfterDelete = null;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            int count = host.Media.Count + host.History.Count;
            if (IsOpen && count > 0 && index >= 0) FocusItem(Math.Min(index, count - 1), FocusState.Keyboard);
        });
    }

    // Opened from the tray: the keyboard is on the first item.
    private void FocusFirstItem()
    {
        if (!IsOpen || host.HistoryIsEmpty) return;
        FocusItem(0, FocusState.Programmatic);
    }

    // ---- dragging out ------------------------------------------------------------

    // One of ours is being dragged: let go over the flyout, it is not something
    // new to send.
    private bool draggingOut, releasedWhileStarting;

    private async void Item_DragStarting(UIElement sender, DragStartingEventArgs args)
    {
        var card = (sender as FlyoutItem)?.Card;
        if (card is { IsReceiving: true })
        {
            args.Cancel = true;
            return;
        }
        draggingOut = true;
        releasedWhileStarting = false;
        bool started = await ItemDrag.FillAsync(host, card, args, () => releasedWhileStarting,
            () => ToastError("Drag it again", "It's ready now."));
        if (!started) draggingOut = false;
    }

    private void Item_DropCompleted(UIElement sender, DropCompletedEventArgs args) => draggingOut = false;
}
