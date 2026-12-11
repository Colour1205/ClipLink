using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// Synced: a card's (or a tile's) menu - the mobile apps' long-press menu.
public sealed partial class SyncedPage
{
    // A finger or a pen held on a card asks for the menu while it is still
    // down (the hold gesture), but held then moved it drags the card out
    // (SyncedPage.DragOut.cs). So the menu waits for the lift: shown then
    // only if the press is still pending, that is, it never became a drag or
    // a scroll. Right-click and Shift+F10 show it at once.
    private Action? menuOnRelease;

    private void Cards_ContextRequested(UIElement sender, ContextRequestedEventArgs args)
    {
        DependencyObject? at = args.OriginalSource as DependencyObject;
        HistoryCard? card = null;
        while (at != null && card == null)
        {
            card = (at as FrameworkElement)?.DataContext as HistoryCard;
            at = VisualTreeHelper.GetParent(at);
        }
        if (card == null) return;
        args.Handled = true;

        var flyout = CardMenu(card);
        // (The position is only there while the event is.)
        Action show = args.TryGetPosition(sender, out var position)
            ? () => flyout.ShowAt(sender, new FlyoutShowOptions { Position = position })
            : () => flyout.ShowAt((FrameworkElement)sender);
        if (pressedCard != null) menuOnRelease = show;
        else show();
    }

    // The press ended (DragOut's release handler): a held press that stayed
    // put opens its menu now - and the lift is not a click on the card.
    private void ShowMenuOnRelease(bool pressStillPending)
    {
        var show = menuOnRelease;
        menuOnRelease = null;
        if (show == null || !pressStillPending) return;
        ActionClicked();
        show();
    }

    private MenuFlyout CardMenu(HistoryCard card)
    {
        var flyout = new MenuFlyout();
        flyout.Items.Add(MenuItem("View", Symbol.View, () => ShowDetail(card)));
        if (card.CanCopy) flyout.Items.Add(MenuItem("Copy", Symbol.Copy, () => Copy(card)));
        if (card.CanOpen)
        {
            flyout.Items.Add(MenuItem("Open", Symbol.OpenFile, () => _ = OpenAsync(card, showInFolder: false)));
            flyout.Items.Add(MenuItem("Show in folder", Symbol.Folder, () => _ = OpenAsync(card, showInFolder: true)));
        }
        flyout.Items.Add(new MenuFlyoutSeparator());
        flyout.Items.Add(MenuItem("Delete", Symbol.Delete, () => _ = DeleteAsync(card)));
        return flyout;
    }

    private static MenuFlyoutItem MenuItem(string text, Symbol symbol, Action click)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new SymbolIcon(symbol) };
        item.Click += (_, _) => click();
        return item;
    }
}
