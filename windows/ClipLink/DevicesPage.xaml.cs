using System.Numerics;
using System.Runtime.InteropServices.WindowsRuntime;
using ClipboardDaemon.Engine;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Streams;

namespace ClipLink;

// Paired and blocked devices (the engine's stable order) - side by side with
// the picked one's detail on a wide window (DevicesPage.Wide.cs) - plus the
// pairing view ("Add device"): the devices nearby that aren't paired, or this
// PC's QR code; and pasting pairing info, pairing by address and Auto
// connect. While it is on screen (open, the page loaded, the window shown and
// not minimised) the engine knows (SetPairingScreenOpen): that ends any quiet
// time for devices whose requests were ignored or removed, and is when When
// pairing lets strangers find this PC.
public sealed partial class DevicesPage : Page, IGoesBack
{
    private readonly EngineHost host = App.Host;
    private bool pairViewOpen;
    private string? pairingPayload;
    private bool pasting; // pasted pairing info is being paired with
    private readonly DelayedIndicator qrBusy;
    private readonly DelayedIndicator pasteBusy;

    public DevicesPage()
    {
        InitializeComponent();
        SetUpPaneDivider();
        qrBusy = new DelayedIndicator(QrProgress);
        pasteBusy = new DelayedIndicator(PasteBusy);
        zoom = new CardZoom(DetailZoom, DetailView, DeviceList, ListBackdrop, DetailCover, null)
        {
            ListTop = () => Header.ContentTop,
        };
        EngineBanner.Track(StatusBanner, host);
        WheelScroll.Attach(DeviceList);
        WheelScroll.Attach(NearbyView);
        WheelScroll.Attach(ThisDeviceView);
        // The list scrolls under the header (a device's detail opens below it).
        Header.Attach(DeviceList);
        PairTitle.ItemsSource = new[] { "Devices", "Add a device" };
        PairSwitch.SelectedIndex = 0;
        _ = new DiscoverabilityButton(DiscoverabilityPicker, host);
        // As tall as the breadcrumb beside it, whose "Devices" goes back.
        PairTitle.SizeChanged += (_, e) => DiscoverabilityPicker.Height = e.NewSize.Height;
        SizeChanged += (_, _) => ApplyLayout();
        Loaded += (_, _) =>
        {
            App.MainAppWindow.OnScreenChanged += UpdatePairingScreen;
            UpdatePairingScreen();
            // A device's detail view follows its row: renamed, connected,
            // blocked, gone.
            host.PairedDevices.CollectionChanged += Devices_Changed;
            host.BlockedDevices.CollectionChanged += Devices_Changed;
            ApplyLayout();
        };
        Unloaded += (_, _) =>
        {
            // Navigated to another page: back to the list, the pairing view off screen.
            App.MainAppWindow.OnScreenChanged -= UpdatePairingScreen;
            host.PairedDevices.CollectionChanged -= Devices_Changed;
            host.BlockedDevices.CollectionChanged -= Devices_Changed;
            CloseDetail();
            zoom.Finish(); // one still closing
            ShowPairView(false);
        };
        QrCard.SizeChanged += (_, e) => LayOutQrCard(e.NewSize.Width);
    }

    // The nearby list's quiet picture, while it is empty.
    public Visibility NoNearby(bool any) => any ? Visibility.Collapsed : Visibility.Visible;

    private void Escape_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        if (GoBack()) args.Handled = true;
    }

    // Escape, Alt+Left or the mouse's back button (MainWindow): a device open
    // in place goes back to the list, and so does the pairing view.
    public bool GoBack()
    {
        if (detailKey != null && !wide)
        {
            CloseDetail(animate: true);
            return true;
        }
        if (!pairViewOpen) return false;
        ShowPairView(false);
        return true;
    }

    private void AddDevice_Click(object sender, RoutedEventArgs e) => ShowPairView(true);

    private void PairTitle_ItemClicked(BreadcrumbBar sender, BreadcrumbBarItemClickedEventArgs args)
    {
        if (args.Index == 0) ShowPairView(false);
    }

    private void ShowPairView(bool open)
    {
        if (open != pairViewOpen)
        {
            // A device still zooming back is put away first: the list it was
            // landing on is about to be hidden under the pairing view.
            if (open) zoom.Finish();
            pairViewOpen = open;
            DeviceList.Visibility = ListTitle.Visibility = AddDeviceButton.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
            PairView.Visibility = PairTitle.Visibility = DiscoverabilityPicker.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            // Wide, the detail pane steps aside for the pairing view and comes back after it.
            if (wide)
            {
                DetailZoom.Visibility = open || detailKey == null ? Visibility.Collapsed : Visibility.Visible;
                SizePane();
            }
            if (open)
            {
                NearbyView.ChangeView(null, 0, null, disableAnimation: true);
                _ = LoadPairingInfoAsync();
                DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low,
                    () => PairSwitch.Focus(FocusState.Programmatic));
            }
            else
            {
                PairResult.IsOpen = false;
                if (wide) FollowFirst();
            }
        }
        UpdatePairingScreen();
    }

    private void UpdatePairingScreen() =>
        host.SetPairingScreenOpen(pairViewOpen && IsLoaded && App.MainAppWindow.IsOnScreen);

    // Nearby, or this PC's code.
    private void PairSwitch_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        bool nearby = PairSwitch.SelectedIndex != 1;
        NearbyView.Visibility = nearby ? Visibility.Visible : Visibility.Collapsed;
        ThisDeviceView.Visibility = nearby ? Visibility.Collapsed : Visibility.Visible;
    }

    // ---- this PC's code ---------------------------------------------------

    private async Task LoadPairingInfoAsync()
    {
        qrBusy.Start();
        CopyPairingButton.IsEnabled = false;
        PairingName.Text = host.Engine.DeviceName;
        PairingFingerprint.Text = $"Fingerprint: {DeviceLabel.Fingerprint(host.Engine.DeviceId)}";
        try
        {
            // Looks up the Tailscale address afresh (runs its CLI).
            string payload = await host.Engine.GetPairingPayloadAsync();
            // The code is a link to the website's /pair page with the pairing
            // info in it (see PairingLink): a phone's own scanner opens its
            // ClipLink app, or the website when it has none. Copy still copies
            // the bare info.
            byte[] png = await Task.Run(() => PairingCode.MakeQr(PairingLink.Wrap(payload)));
            using var stream = new InMemoryRandomAccessStream();
            await stream.WriteAsync(png.AsBuffer());
            stream.Seek(0);
            var image = new BitmapImage();
            await image.SetSourceAsync(stream);
            pairingPayload = payload;
            QrImage.Source = image;
            CopyPairingButton.IsEnabled = true;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't make the pairing code: {ex.Message}");
            App.MainAppWindow.ToastError("Couldn't make the pairing code", ex.Message);
        }
        finally
        {
            qrBusy.Stop();
        }
    }

    // Side by side when there's room, the text under the code when not.
    private void LayOutQrCard(double width)
    {
        bool narrow = width < 480;
        Grid.SetRow(QrText, narrow ? 1 : 0);
        Grid.SetColumn(QrText, narrow ? 0 : 1);
        Grid.SetColumnSpan(QrText, narrow ? 2 : 1);
        QrText.Margin = narrow ? new Thickness(0, 16, 0, 0) : new Thickness(24, 4, 0, 0);
    }

    private void CopyPairingInfo_Click(object sender, RoutedEventArgs e)
    {
        if (pairingPayload == null) return;
        if (!host.CopyText(pairingPayload)) App.MainAppWindow.ToastError("Couldn't copy", "Try again.");
    }

    // ---- the other ways to pair ----------------------------------------------

    // Pairing info (or a pairing link, or an address) copied on another
    // device or from the website: paired with straight from the clipboard.
    private async void PastePairing_Click(object sender, RoutedEventArgs e)
    {
        if (pasting) return;
        string text;
        try
        {
            var content = Clipboard.GetContent();
            text = content.Contains(StandardDataFormats.Text) ? (await content.GetTextAsync()).Trim() : "";
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] couldn't read the clipboard: {ex.Message}");
            text = "";
        }
        if (text.Length == 0)
        {
            PairOutcomeText.Show(PairResult, InfoBarSeverity.Warning, "Nothing to paste", "Copy the other device's pairing info first.");
            return;
        }
        pasting = true;
        PastePairingButton.IsEnabled = false;
        PairResult.IsOpen = false;
        pasteBusy.Start();
        try
        {
            // Never throws; up to ~20 s when nothing answers.
            var outcome = await host.Engine.PairByAddressAsync(text);
            Console.WriteLine($"[app] pair by pasted info: {outcome}");
            PairOutcomeText.Show(PairResult, outcome);
        }
        finally
        {
            pasting = false;
            PastePairingButton.IsEnabled = true;
            pasteBusy.Stop();
        }
    }

    private async void EnterAddress_Click(object sender, RoutedEventArgs e) => await PairByAddressDialog.ShowAsync(host);

    private void AutoConnect_Click(object sender, RoutedEventArgs e) => App.MainAppWindow.OpenAutoConnect();

    // ---- device rows --------------------------------------------------------

    private static DeviceRow? RowOf(object sender) => (sender as FrameworkElement)?.DataContext as DeviceRow;

    // The menu on a card's three dots, and on its right-click: block it (or,
    // for a blocked one, unblock it).
    private MenuFlyout MenuFor(DeviceRow row)
    {
        var flyout = new MenuFlyout();
        if (row.Blocked)
        {
            var unblock = new MenuFlyoutItem { Text = "Unblock", Icon = new FontIcon { Glyph = "\uE785" } };
            unblock.Click += (_, _) => Unblock(row);
            flyout.Items.Add(unblock);
        }
        else
        {
            var block = new MenuFlyoutItem { Text = "Block", Icon = new FontIcon { Glyph = "\uE72E" } };
            block.Click += async (_, _) => await BlockAsync(row);
            flyout.Items.Add(block);
        }
        return flyout;
    }

    private void More_Click(object sender, RoutedEventArgs e)
    {
        if (RowOf(sender) is not { } row) return;
        MenuFor(row).ShowAt((FrameworkElement)sender);
    }

    // Right-click or Shift+F10 on a row.
    private void Device_ContextRequested(UIElement sender, ContextRequestedEventArgs args)
    {
        if (RowOf(sender) is not { } row) return;
        var flyout = MenuFor(row);
        if (args.TryGetPosition(sender, out var position)) flyout.ShowAt(sender, new FlyoutShowOptions { Position = position });
        else flyout.ShowAt((FrameworkElement)sender);
        args.Handled = true;
    }

    // A click anywhere on the card opens the device - except on one of its
    // own buttons, which do their own thing.
    private void Device_Tapped(object sender, TappedRoutedEventArgs e)
    {
        for (var element = e.OriginalSource as DependencyObject; element != null && !ReferenceEquals(element, sender); element = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetParent(element))
        {
            if (element is Microsoft.UI.Xaml.Controls.Primitives.ButtonBase) return;
        }
        if (RowOf(sender) is { } row) ShowDetail(row);
    }

    private void OpenDetail_Click(object sender, RoutedEventArgs e)
    {
        if (RowOf(sender) is { } row) ShowDetail(row);
    }

    // Blocking a trusted device also removes it, so that one asks first.
    private async Task BlockAsync(DeviceRow row)
    {
        string name = row.Title;
        if (row.Trusted)
        {
            bool confirmed = await App.MainAppWindow.ConfirmAsync($"Block {name}?",
                "It stops syncing and can't ask to pair until you unblock it.",
                "Block");
            if (!confirmed) return;
        }
        host.Engine.BlockDevice(row.PublicKey);
    }

    // (An unblocked device is not paired again: it has to pair like any other.)
    private void Unblock(DeviceRow row)
    {
        host.Engine.UnblockDevice(row.PublicKey);
    }

    // ---- one device in full -------------------------------------------------------

    private string? detailKey;
    private DeviceRow? detailRow;

    // Only paired and blocked devices have a detail view (a nearby one is on
    // the pairing view); one that becomes neither leaves it.
    private DeviceRow? FindRow(string key) =>
        host.PairedDevices.Concat(host.BlockedDevices).FirstOrDefault(row => row.PublicKey == key);

    private void ShowDetail(DeviceRow row)
    {
        if (wide)
        {
            ShowInPane(row);
            return;
        }
        // Already open, or opening (a second click on it).
        if (detailKey == row.PublicKey) return;
        // One still closing is put away at once: the list takes taps while a
        // device closes, and the one tapped opens now.
        zoom.Finish();
        // The tapped card zooms into the detail view, as a Synced card does:
        // where it is, is taken now, while the list is still showing.
        var face = MotionPreference.Enabled ? CardOf(row.PublicKey) : null;
        var at = CardZoom.WindowRect(face);
        // (The cards, not the list: the list sits under the header and stays
        // put, but its cards move with the header's height.)
        var listWas = CardZoom.LayoutOrigin(DeviceListContent);
        detailKey = row.PublicKey;
        // The header is the device's at once (nothing slides in). The list stays
        // on screen behind the card that grows, until the detail covers it.
        ListTitle.Visibility = AddDeviceButton.Visibility = Visibility.Collapsed;
        DetailTitle.Visibility = DetailZoom.Visibility = Visibility.Visible;
        RefreshDetail();
        DetailView.ChangeView(null, 0, null, disableAnimation: true);
        if (face == null || at is not { } from || !ZoomIn(face, from, listWas)) DeviceList.Visibility = Visibility.Collapsed;
        // Keyboard users land on the breadcrumb (back to the list), not on
        // Remove: that acts at once, so a stray Enter would unpair the device.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low,
            () => DetailTitle.Focus(FocusState.Programmatic));
    }

    // Back to the list: the detail zooms back onto its card (not when it is
    // the page being left or the device that went away). The list is back at
    // once and takes taps while it does: a device tapped meanwhile opens at once.
    private void CloseDetail(bool animate = false)
    {
        if (detailKey is not { } key) return;
        if (wide)
        {
            ClearPane();
            return;
        }
        bool zoomBack = animate && MotionPreference.Enabled && !pairViewOpen && DetailZoom.ActualWidth > 0;
        // (Before the list is shown: an open still running would put it away as it ends.)
        if (!zoomBack) zoom.Finish();
        detailKey = null;
        if (detailRow != null) detailRow.PropertyChanged -= DetailRow_Changed;
        detailRow = null;
        var viewWas = CardZoom.LayoutOrigin(DetailZoom);
        DetailTitle.Visibility = Visibility.Collapsed;
        if (!pairViewOpen)
        {
            ListTitle.Visibility = AddDeviceButton.Visibility = DeviceList.Visibility = Visibility.Visible;
        }
        CardZoom.Nudge(DeviceList, Vector2.Zero);
        if (zoomBack)
        {
            zoom.Hold(() => DetailZoom.Visibility = Visibility.Collapsed);
            ZoomBack(key, viewWas);
        }
        else
        {
            DetailZoom.Visibility = Visibility.Collapsed;
        }
    }

    // ---- a card zooming into the detail view, and back -------------------------------

    private CardZoom zoom = null!;

    // A device card's first line is this far in from its top (its content's
    // padding), for the detail's first line to ride there as it zooms.
    private const double CardInset = 12;

    // The card on screen for a device, if it has one.
    private FrameworkElement? CardOf(string key)
    {
        if (FindRow(key) is not { } row) return null;
        foreach (var list in new[] { PairedList, BlockedList })
        {
            if (list.ContainerFromItem(row) is DependencyObject container && CardZoom.FindNamed(container, "CardFace") is { } face) return face;
        }
        return null;
    }

    // Starts the zoom out of the card, the detail now laid out over the list.
    // False when there is none.
    private bool ZoomIn(FrameworkElement face, ZoomMorph.Rect at, Vector2 listWas)
    {
        try
        {
            UpdateLayout();
            Header.Sync();
            UpdateLayout();
            var origin = CardZoom.LayoutOrigin(DetailZoom);
            // The cards stay where they were, though the header above them may
            // have changed height (the breadcrumb is a little taller than the title).
            CardZoom.Nudge(DeviceList, listWas - CardZoom.LayoutOrigin(DeviceListContent));
            var plan = new CardZoom.Plan(CardZoom.Relative(at, origin), face, CardInset, Vector2.Zero, null);
            bool zooming = zoom.Open(plan, () =>
            {
                // Covered by the detail now.
                DeviceList.Visibility = Visibility.Collapsed;
                CardZoom.Nudge(DeviceList, Vector2.Zero);
            });
            if (zooming) return true;
        }
        catch (Exception ex)
        {
            // Only the movement is lost.
            Console.WriteLine($"[app] card zoom failed: {ex.Message}");
        }
        CardZoom.Nudge(DeviceList, Vector2.Zero);
        return false;
    }

    // Shrinks the held detail back onto the device's card, once the list has
    // been laid out again (its cards are all made: it is not virtualized).
    // viewWas: where the detail was in the window before the header changed back.
    private void ZoomBack(string key, Vector2 viewWas)
    {
        try
        {
            UpdateLayout();
            Header.Sync();
            UpdateLayout();
            var origin = CardZoom.LayoutOrigin(DetailZoom);
            var face = CardOf(key);
            ZoomMorph.Rect? at = CardZoom.WindowRect(face) is { } rect ? CardZoom.Relative(rect, origin) : null;
            // Not on screen (gone): toward the middle, fading.
            zoom.Shrink(new CardZoom.Plan(at, at != null ? face : null, CardInset, viewWas - origin, null));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[app] card zoom failed: {ex.Message}");
            zoom.Finish();
        }
    }

    private void DetailTitle_ItemClicked(BreadcrumbBar sender, BreadcrumbBarItemClickedEventArgs args)
    {
        if (args.Index == 0) CloseDetail(animate: true);
    }

    // A row can move between the lists (trusted, blocked) - a new row - or go
    // altogether (a discovered device that went quiet).
    private void Devices_Changed(object? sender, System.Collections.Specialized.NotifyCollectionChangedEventArgs e)
    {
        if (detailKey != null) RefreshDetail();
        else if (wide && !pairViewOpen) FollowFirst();
    }

    private void DetailRow_Changed(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (detailKey != null) RefreshDetail();
    }

    private void RefreshDetail()
    {
        if (detailKey is not { } key) return;
        if (FindRow(key) is not { } row)
        {
            CloseDetail(); // it left the list while its view was open
            if (wide && !pairViewOpen) FollowFirst();
            return;
        }
        if (!ReferenceEquals(row, detailRow))
        {
            if (detailRow != null) detailRow.PropertyChanged -= DetailRow_Changed;
            detailRow = row;
            row.PropertyChanged += DetailRow_Changed;
        }

        DetailTitle.ItemsSource = new[] { "Devices", row.Title };
        PaneTitle.Text = row.Title;
        DetailRemove.Visibility = row.Trusted ? Visibility.Visible : Visibility.Collapsed;
        DetailBlockText.Text = row.Blocked ? "Unblock" : "Block";
        DetailBlockIcon.Glyph = row.Blocked ? "" : "";

        // Every address it can be reached at; the one the live connection runs
        // over is marked.
        DetailAddresses.Children.Clear();
        foreach (string address in row.Addresses)
        {
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            line.Children.Add(new TextBlock
            {
                Text = address,
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Consolas"),
                IsTextSelectionEnabled = true,
                VerticalAlignment = VerticalAlignment.Center,
            });
            if (address == row.ConnectedAddress)
            {
                line.Children.Add(new TextBlock
                {
                    Text = "In use",
                    Style = (Style)Application.Current.Resources["CaptionSecondary"],
                    VerticalAlignment = VerticalAlignment.Center,
                });
            }
            DetailAddresses.Children.Add(line);
        }
        DetailNoAddresses.Visibility = row.Addresses.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        // The fingerprint comes from the id, so it is the same on every device
        // that shows it - a name is whatever the device calls itself. (Never
        // the full id: the fingerprint is what devices are told apart by.)
        DetailFacts.Text =
            $"Status: {row.Status}\n" +
            $"Name: {row.Listing.Name ?? "not known yet"}\n" +
            $"Fingerprint: {DeviceLabel.Fingerprint(row.PublicKey)}";
    }

    private void DetailRemove_Click(object sender, RoutedEventArgs e)
    {
        if (detailRow is { } row) Remove(row);
    }

    private async void DetailBlock_Click(object sender, RoutedEventArgs e)
    {
        if (detailRow is not { } row) return;
        if (row.Blocked) Unblock(row);
        else await BlockAsync(row);
    }

    // A nearby device: trusted here. (It connects once it trusts this PC
    // too; it then leaves the nearby list for the paired one.)
    private void Pair_Click(object sender, RoutedEventArgs e)
    {
        if (RowOf(sender) is { } row) host.Engine.TrustDevice(row.PublicKey);
    }

    private void Remove_Click(object sender, RoutedEventArgs e)
    {
        if (RowOf(sender) is { } row) Remove(row);
    }

    // At once, no "are you sure": it is undone by pairing again, and the row
    // leaving the list says it worked.
    private void Remove(DeviceRow row) => host.Engine.UntrustDevice(row.PublicKey);
}
