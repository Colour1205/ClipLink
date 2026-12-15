using System.Collections.Specialized;
using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;

namespace ClipLink;

// The tray flyout: a left click on the tray icon opens it above the
// notification area (a double click opens the window, as before). The synced
// history at hand: copy an item with a click, drag it out, drop things in to
// send them. Made the first time it opens and kept; while hidden it is let go
// of the history (nothing to update) and does no work.
public sealed partial class TrayFlyout : Window, IItemFeedback
{
    private readonly EngineHost host;

    internal TrayFlyout(EngineHost host)
    {
        this.host = host;
        InitializeComponent();
        Root.RequestedTheme = App.ThemeOverride;
        AppImage.Source = new BitmapImage(new Uri(AppIcon.Path)) { DecodePixelWidth = 56 };
        SetUpChrome();
        // Let go before a drag got going (see Item_DragStarting).
        Root.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => releasedWhileStarting = true), true);
        // A pen, or a finger held on it, drags a tile or a clip out, as the
        // mouse does, rather than panning the strip or the list.
        _ = new ScrollerDrag(Root, at => at as FlyoutItem, Body, TileScroller);
    }

    // ---- while it shows ------------------------------------------------------

    // The history and the device count, only while it shows.
    private void Attach()
    {
        Tiles.ItemsSource = host.Media;
        Clips.ItemsSource = host.History;
        host.PropertyChanged += Host_PropertyChanged;
        host.History.CollectionChanged += History_CollectionChanged;
        host.Media.CollectionChanged += History_CollectionChanged;
        UpdateStatus();
        UpdateSections();
    }

    private void Detach()
    {
        host.PropertyChanged -= Host_PropertyChanged;
        host.History.CollectionChanged -= History_CollectionChanged;
        host.Media.CollectionChanged -= History_CollectionChanged;
        Tiles.ItemsSource = null;
        Clips.ItemsSource = null;
        focusAfterDelete = null;
    }

    private void Host_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(EngineHost.ConnectedCount) or nameof(EngineHost.ConnectionSummary)) UpdateStatus();
    }

    private void History_CollectionChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        UpdateSections();
        FollowDelete();
    }

    // "2 connected" with a green dot; with none, what the Synced page says.
    private void UpdateStatus()
    {
        int connected = host.IsFaulted ? 0 : host.ConnectedCount;
        StatusDot.Visibility = connected > 0 ? Visibility.Visible : Visibility.Collapsed;
        StatusText.Text = connected > 0 ? $"{connected} connected" : host.ConnectionSummary;
    }

    private void UpdateSections()
    {
        MediaSection.Visibility = host.HasMedia ? Visibility.Visible : Visibility.Collapsed;
        ClipsSection.Visibility = host.History.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyState.Visibility = host.HistoryIsEmpty ? Visibility.Visible : Visibility.Collapsed;
        ClearButton.IsEnabled = !host.HistoryIsEmpty;
    }

    // ---- the header's actions ------------------------------------------------

    private void OpenApp_Click(object sender, RoutedEventArgs e)
    {
        Hide();
        App.Instance.ShowMainWindow();
    }

    private void Clear_Click(object sender, RoutedEventArgs e) => ItemActions.Clear(host);

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        Hide();
        App.MainAppWindow.ShowSettings();
    }

    private void Root_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != Windows.System.VirtualKey.Escape || dialog != null) return;
        e.Handled = true;
        Hide();
    }

    // ---- asking and telling (IItemFeedback) ----------------------------------------

    // The confirmation showing, if any: it goes with the flyout.
    private ContentDialog? dialog;

    public void ToastError(string title, string? message = null) => ErrorToast.Show(ToastHost, title, message, maxWidth: 356);

    public async Task<bool> ConfirmAsync(string title, string? message, string confirmText)
    {
        dialog?.Hide();
        var shown = Confirmation.Dialog(title, message, confirmText);
        shown.XamlRoot = Root.XamlRoot;
        shown.RequestedTheme = Root.ActualTheme;
        dialog = shown;
        try
        {
            return await shown.ShowAsync() == ContentDialogResult.Secondary;
        }
        finally
        {
            if (dialog == shown) dialog = null;
        }
    }
}
