using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace ClipLink;

// Synced's one scroller: the Files & media strip, "Clips" and the cards move
// together, and pass under the page's header, which stays put. At rest
// nothing is under it (the content starts below it); once something is, the
// header is Windows' in-app acrylic, so what is under it shows blurred.
public sealed partial class SyncedPage
{
    // The cards' list scrolls by itself (ItemsView): inside the page's
    // scroller it is as tall as its cards, and its own scrolling would only
    // take the wheel and touch away from the page's. False until the list
    // has made its ScrollView (with its template).
    private bool TurnOffCardsScrolling()
    {
        if (Cards.ScrollView is not { } scroll) return false;
        scroll.VerticalScrollMode = ScrollingScrollMode.Disabled;
        scroll.HorizontalScrollMode = ScrollingScrollMode.Disabled;
        scroll.ZoomMode = ScrollingZoomMode.Disabled;
        scroll.IgnoredInputKinds = ScrollingInputKinds.All;
        scroll.VerticalScrollBarVisibility = ScrollingScrollBarVisibility.Hidden;
        // New items arrive at the top: nothing follows the card that used to
        // be first (the default anchoring).
        scroll.VerticalAnchorRatio = double.NaN;
        return true;
    }

    private void Header_SizeChanged(object sender, SizeChangedEventArgs e) => FitToHeader();

    // The content starts below the header, and the scroll bar too. Not while
    // an item is open in place (narrow): the header is the item's then, and
    // the list - hidden - keeps its place for when it comes back.
    private void FitToHeader()
    {
        if (detail != null && !wide) return;
        double height = Header.ActualHeight;
        if (ListContent.Padding.Top != height) ListContent.Padding = new Thickness(0, height, 0, 0);
        if (CardZoom.FindNamed(ListScroller, "VerticalScrollBar") is ScrollBar bar) bar.Margin = new Thickness(0, height, 0, 0);
    }

    private void ListScroller_ViewChanged(object? sender, ScrollViewerViewChangedEventArgs e) => UpdateHeaderBackdrop(animate: true);

    // The acrylic, while something is under the header: faded in and out as
    // the list scrolls; at once as the list goes away and comes back (an item
    // opened in place, and closed). While an item zooms open and back the
    // list is still showing, drawn around it, under the header: the acrylic
    // stays for that.
    private void FollowListForHeaderBackdrop() =>
        ListScroller.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => UpdateHeaderBackdrop(animate: false));

    private void UpdateHeaderBackdrop(bool animate)
    {
        double opacity = ListScroller.Visibility == Visibility.Visible && ListScroller.VerticalOffset > 0.5 ? 1 : 0;
        if (HeaderBackdrop.Opacity == opacity) return;
        var transition = HeaderBackdrop.OpacityTransition;
        if (!animate) HeaderBackdrop.OpacityTransition = null;
        HeaderBackdrop.Opacity = opacity;
        if (!animate) HeaderBackdrop.OpacityTransition = transition;
    }

    // "Clips" over the cards, when the strip is above them.
    private void UpdateClipsHeading() =>
        ClipsHeading.Visibility = host.HasMedia && host.History.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

    // Whether any of a card (its place in the window) can be seen: inside the
    // scroller, below the header.
    private bool InView(ZoomMorph.Rect card)
    {
        if (CardZoom.WindowRect(ListScroller) is not { } view) return false;
        double top = view.Y + Header.ActualHeight;
        return card.Y + card.H > top && card.Y < view.Y + view.H && card.X + card.W > view.X && card.X < view.X + view.W;
    }
}
