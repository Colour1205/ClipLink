using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// Synced on a wide window (WideLayout): the full view is a preview pane in the
// right column, beside the strip and the cards, instead of opening in place.
// It shows the card picked there, or the newest while none is (as the
// HarmonyOS tablet does). No zoom: nothing is covered. A narrow window keeps
// the in-place view and its zoom.
public sealed partial class SyncedPage
{
    private bool wide;
    // The pane's card was clicked; otherwise it follows the newest.
    private bool picked;
    private bool paneUpdateQueued;

    private bool IsShown(HistoryCard card) => host.History.Contains(card) || host.Media.Contains(card);

    private void ApplyLayout()
    {
        if (XamlRoot == null) return;
        bool nowWide = WideLayout.IsWide(XamlRoot.Size.Width);
        if (nowWide != wide)
        {
            zoom.Finish();
            if (nowWide) EnterWide();
            else LeaveWide();
        }
        if (!wide) return;
        if (detail == null) FollowNewest();
        SizePane();
    }

    // Wide, the pane takes its column only while it shows a card: with nothing
    // synced, the list (and its empty state) has the whole page.
    private void SizePane()
    {
        bool shown = wide && DetailZoom.Visibility == Visibility.Visible;
        PaneColumn.Width = new GridLength(shown ? WideLayout.PaneWidth(ActualWidth, App.Settings.SyncedPaneWidth) : 0);
        PaneDivider.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SetUpPaneDivider()
    {
        PaneDivider.Resized += (_, grow) =>
        {
            App.Settings.SyncedPaneWidth = WideLayout.PaneWidth(ActualWidth, PaneColumn.Width.Value + grow);
            SizePane();
        };
        PaneDivider.ResizeFinished += (_, _) => App.Settings.Save();
        PaneDivider.ResetRequested += (_, _) =>
        {
            App.Settings.SyncedPaneWidth = null;
            SizePane();
            App.Settings.Save();
        };
    }

    private void EnterWide()
    {
        // A card open in place stays open, now in the pane.
        var open = detail;
        if (open != null) ShowListChrome();
        wide = true;
        Grid.SetColumn(DetailZoom, 1);
        Grid.SetRow(DetailZoom, 0);
        Grid.SetRowSpan(DetailZoom, 2);
        DetailInner.Margin = new Thickness(24, 20, 36, 32);
        DetailZoom.Background = (Brush)Application.Current.Resources["LayerFillColorDefaultBrush"];
        DetailZoom.BorderBrush = (Brush)Application.Current.Resources["CardStrokeColorDefaultBrush"];
        DetailZoom.BorderThickness = new Thickness(1, 0, 0, 0);
        PaneHeading.Visibility = Visibility.Visible;
        Cards.SelectionMode = ItemsViewSelectionMode.Single;
        if (open != null) ShowInPane(open, picked: true);
    }

    private void LeaveWide()
    {
        ClearPane();
        wide = false;
        SizePane();
        Grid.SetColumn(DetailZoom, 0);
        Grid.SetRow(DetailZoom, 1);
        Grid.SetRowSpan(DetailZoom, 1);
        DetailInner.Margin = (Thickness)Application.Current.Resources["PageContentMargin"];
        DetailZoom.Background = null;
        DetailZoom.BorderThickness = new Thickness(0);
        PaneHeading.Visibility = Visibility.Collapsed;
        Cards.SelectionMode = ItemsViewSelectionMode.None;
    }

    // Navigated away: back to the cards (wide: back to following the newest).
    private void LeavePage()
    {
        if (wide) ClearPane();
        else ShowList();
    }

    private void ShowInPane(HistoryCard card, bool picked)
    {
        this.picked = picked;
        if (detail != card)
        {
            if (detail != null) detail.PropertyChanged -= Detail_PropertyChanged;
            detail = card;
            card.PropertyChanged += Detail_PropertyChanged;
            ShowDetailContent(card);
            UpdateDetail();
            DetailView.ChangeView(null, 0, null, disableAnimation: true);
        }
        DetailZoom.Visibility = Visibility.Visible;
        SizePane();
        SelectInList(card);
    }

    private void ClearPane()
    {
        picked = false;
        if (detail != null) detail.PropertyChanged -= Detail_PropertyChanged;
        detail = null;
        PutDetailAway();
        if (wide) Cards.DeselectAll();
        SizePane();
    }

    private void FollowNewest()
    {
        if (host.NewestCard is { } newest) ShowInPane(newest, picked: false);
        else ClearPane();
    }

    // The picked card marked in the list (a tile has no mark there).
    private void SelectInList(HistoryCard card)
    {
        int index = host.History.IndexOf(card);
        if (index < 0) Cards.DeselectAll();
        else if (!Cards.IsSelected(index)) Cards.Select(index);
    }

    // The strip or the cards changed. Narrow: the item open in place went, so
    // back to the list. Wide: the pane follows the newest unless a card still
    // there was picked (worked out once the whole update is in).
    private void OnShownCardsChanged()
    {
        if (!wide)
        {
            if (detail != null && !IsShown(detail)) ShowList();
            return;
        }
        if (paneUpdateQueued) return;
        paneUpdateQueued = true;
        DispatcherQueue.TryEnqueue(() =>
        {
            paneUpdateQueued = false;
            if (!wide || XamlRoot == null) return;
            if (detail is { } card && picked && IsShown(card)) SelectInList(card);
            else FollowNewest();
        });
    }
}
