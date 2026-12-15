using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;

namespace ClipLink;

// A page header that the page's scrolling content runs under, as in Windows
// 11's own apps. How a page uses it:
//   - the header and the ScrollViewer share the page's top: put the scroller
//     in the same grid cell as the header (or spanning the header's row);
//   - <local:PageHeaderHost> wraps the header's content (it adds the page's
//     side and top margins, PageMargin, and draws over the scroller);
//   - Attach(scroller) in the page's constructor: the scroller's content gets
//     a top margin as tall as the header (kept in step as the header changes
//     height), its scroll bar starts under the header, and the header turns
//     acrylic once that scroller has moved off its top.
// Several scrollers can be attached: only the visible ones count.
[ContentProperty(Name = nameof(Body))]
public sealed partial class PageHeaderHost : UserControl
{
    private sealed record Entry(ScrollViewer Scroller, FrameworkElement Content, Thickness BaseMargin);

    private readonly List<Entry> entries = new();
    private double height;
    // Scrolling off the top fades the acrylic in (Windows' fast duration); a
    // list coming back already scrolled gets it at once - fading, the list
    // would show through the header's title for a moment.
    private readonly ScalarTransition fade = new() { Duration = TimeSpan.FromMilliseconds(167) };

    public PageHeaderHost()
    {
        InitializeComponent();
        SizeChanged += (_, _) => Sync();
        // What shows can change without a scroll (a view opened or closed over
        // the list): checked after each layout pass while on screen.
        Loaded += (_, _) => LayoutUpdated += OnLayoutUpdated;
        Unloaded += (_, _) => LayoutUpdated -= OnLayoutUpdated;
    }

    // The header's own content (the title, its buttons, a banner).
    public object? Body
    {
        get => Presenter.Content;
        set => Presenter.Content = value;
    }

    // How far down the attached scrollers' content starts: the header's
    // height, as last applied.
    public double ContentTop => height;

    // The content brought in line with the header's height now, rather than
    // when its SizeChanged comes: for a page that measures where things are
    // straight after changing the header (a zoom starting).
    public void Sync()
    {
        if (ActualHeight == height) return;
        height = ActualHeight;
        foreach (var entry in entries) Pad(entry);
    }

    public void Attach(ScrollViewer scroller)
    {
        if (entries.Any(entry => entry.Scroller == scroller)) return;
        if (scroller.Content is not FrameworkElement content) return;
        var entry = new Entry(scroller, content, content.Margin);
        entries.Add(entry);
        scroller.ViewChanged += Scroller_ViewChanged;
        scroller.Loaded += Scroller_Loaded;
        Pad(entry);
        ShowBackdrop(animate: false);
    }

    private void Scroller_ViewChanged(object? sender, ScrollViewerViewChangedEventArgs e) => ShowBackdrop(animate: true);

    // Its template (and with it the scroll bar) is there now.
    private void Scroller_Loaded(object sender, RoutedEventArgs e)
    {
        if (entries.FirstOrDefault(entry => ReferenceEquals(entry.Scroller, sender)) is { } entry) Pad(entry);
    }

    private void OnLayoutUpdated(object? sender, object e) => ShowBackdrop(animate: false);

    private void Pad(Entry entry)
    {
        var margin = entry.BaseMargin;
        margin.Top += height;
        if (entry.Content.Margin != margin) entry.Content.Margin = margin;
        if (VerticalBarOf(entry.Scroller) is { } bar && bar.Margin.Top != height) bar.Margin = new Thickness(0, height, 0, 0);
    }

    // Acrylic while a visible attached scroller is off its top.
    private void ShowBackdrop(bool animate)
    {
        bool scrolled = entries.Any(entry => entry.Scroller.VerticalOffset > 0.5 && IsShowing(entry.Scroller));
        double opacity = scrolled ? 1 : 0;
        if (Backdrop.Opacity == opacity) return;
        Backdrop.OpacityTransition = animate ? fade : null;
        Backdrop.Opacity = opacity;
    }

    // Neither it nor anything it is in is collapsed.
    private static bool IsShowing(UIElement element)
    {
        for (DependencyObject? at = element; at != null; at = VisualTreeHelper.GetParent(at))
        {
            if (at is UIElement { Visibility: Visibility.Collapsed }) return false;
        }
        return element.XamlRoot != null;
    }

    private static ScrollBar? VerticalBarOf(DependencyObject root)
    {
        int count = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is ScrollBar { Name: "VerticalScrollBar" } bar) return bar;
            // Not into the content: a scroller inside it has its own bar.
            if (child is ScrollContentPresenter) continue;
            if (VerticalBarOf(child) is { } found) return found;
        }
        return null;
    }
}
