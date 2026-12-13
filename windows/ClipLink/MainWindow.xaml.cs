using System.Runtime.InteropServices;
using ClipboardDaemon.Engine;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics;
using Windows.System;
using WinRT.Interop;

namespace ClipLink;

public sealed partial class MainWindow : Window, IItemFeedback
{
    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint hwnd);

    private readonly EngineHost host;
    private readonly nint hwnd;
    private bool isActive;
    // Only one dialog at a time: a new one replaces whatever is showing.
    private ContentDialog? openDialog;
    // The Trust/Ignore prompt showing now, and whose request it is.
    private (string DeviceId, ContentDialog Dialog)? pairingPrompt;
    // The same prompt as a notification, for when the window isn't in front.
    private readonly PairingNotifications notifications;
    // The device rows under Synced and Devices.
    private readonly NavDeviceItems deviceItems;

    internal MainWindow(EngineHost host)
    {
        this.host = host;
        InitializeComponent();
        hwnd = WindowNative.GetWindowHandle(this);

        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        Root.RequestedTheme = App.ThemeOverride;
        AppWindow.SetIcon(AppIcon.Path);
        AppTitleBar.IconSource = new ImageIconSource { ImageSource = new BitmapImage(new Uri(AppIcon.Path)) { DecodePixelWidth = 32 } };
        if (!App.Options.IsDefaultLabel)
        {
            // A test copy - make it obvious which one this is.
            Title = AppTitleBar.Title = $"ClipLink ({App.Options.Label})";
        }
        SetSize();

        // The close button only hides the window (ClipLink keeps syncing
        // from the tray); Quit really closes it.
        AppWindow.Closing += (_, e) =>
        {
            if (!App.IsQuitting)
            {
                e.Cancel = true;
                AppWindow.Hide();
            }
        };
        AppWindow.Changed += (_, e) =>
        {
            if (e.DidVisibilityChange || e.DidPresenterChange) OnScreenChanged?.Invoke();
        };
        Activated += (_, e) =>
        {
            isActive = e.WindowActivationState != WindowActivationState.Deactivated;
            // Brought to the front (by the notification, or by hand) with a
            // request still waiting: it is a dialog now.
            if (isActive) OnBroughtToFront();
        };

        notifications = new PairingNotifications((answer, deviceId) => DispatcherQueue.TryEnqueue(() => OnNotificationAnswered(answer, deviceId)));
        notifications.Register();
        host.ItemsArrived += OnItemsArrived;
        host.PairingRequested += OnPairingRequested;
        host.PairingResolved += OnPairingResolved;
        App.Updates.State.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(UpdateState.HasUpdate)) UpdateSettingsBadge();
        };
        RootNavigation.IsPaneOpen = !App.Settings.NavPaneCollapsed;
        UpdateToastMargin();
        deviceItems = new NavDeviceItems(RootNavigation, DevicesSeparator, host);
        host.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(EngineHost.DeviceFilter)) FollowDeviceFilter();
        };
        RootNavigation.SelectedItem = RootNavigation.MenuItems[0];
        ListenForBack();
    }

    // A dot on Settings while an update is waiting, so it's seen from any page.
    private void UpdateSettingsBadge()
    {
        bool waiting = App.Updates.State.HasUpdate;
        UpdateBadge.Visibility = waiting ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(SettingsItem, waiting ? "Settings, update available" : "Settings");
    }

    // Open (icons and labels) or collapsed to icons only: remembered.
    private void RootNavigation_PaneChanged(NavigationView sender, object args)
    {
        UpdateToastMargin();
        if (App.Settings.NavPaneCollapsed == !sender.IsPaneOpen) return;
        App.Settings.NavPaneCollapsed = !sender.IsPaneOpen;
        App.Settings.Save();
    }

    // Toasts sit centred under the content, not under the pane.
    private void UpdateToastMargin() =>
        ToastHost.Margin = new Thickness(RootNavigation.IsPaneOpen ? RootNavigation.OpenPaneLength : RootNavigation.CompactPaneLength, 0, 0, 16);

    // 1200 x 760 (in device-independent pixels; wide enough for Synced's
    // preview pane beside the cards), in the middle of the screen it opens on.
    private void SetSize()
    {
        double scale = GetDpiForWindow(hwnd) / 96.0;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        int width = Math.Min((int)(1200 * scale), area.Width);
        int height = Math.Min((int)(760 * scale), area.Height);
        AppWindow.MoveAndResize(new RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(560 * scale);
            presenter.PreferredMinimumHeight = (int)(480 * scale);
        }
    }

    // On the screen and not minimised: what the pairing view's Discoverability
    // (When pairing) needs to know.
    public bool IsOnScreen => AppWindow.IsVisible
        && AppWindow.Presenter is not OverlappedPresenter { State: OverlappedPresenterState.Minimized };

    // ... and also the window in front of the others.
    public bool IsInFront => IsOnScreen && isActive;

    // IsOnScreen may have changed: shown, hidden to the tray, minimised or restored.
    public event Action? OnScreenChanged;

    // Brings the window to the front, from the tray or a second launch.
    public void Present()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        AppWindow.Show();
        Activate();
        SetForegroundWindow(hwnd);
    }

    // ---- pages ----------------------------------------------------------------

    // A device row shows Synced narrowed to that device; the Synced row shows
    // every device.
    private void RootNavigation_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        object? tag = args.SelectedItemContainer?.Tag;
        if (NavDeviceItems.DeviceIdOf(tag) is { } deviceId)
        {
            host.SetDeviceFilter(deviceId);
            Show(typeof(SyncedPage));
            return;
        }
        Type? page = (tag as string) switch
        {
            "synced" => typeof(SyncedPage),
            "devices" => typeof(DevicesPage),
            "settings" => typeof(SettingsPage),
            _ => null,
        };
        if (page == typeof(SyncedPage)) host.SetDeviceFilter(DeviceSources.AllDevices);
        if (page != null) Show(page);
    }

    // Settings clicked again from one of its own pages (Auto connect): back to Settings.
    private void RootNavigation_ItemInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        if ((args.InvokedItemContainer?.Tag as string) == "settings") Show(typeof(SettingsPage));
    }

    private void Show(Type page)
    {
        if (ContentFrame.CurrentSourcePageType != page) ContentFrame.Navigate(page);
    }

    // Selecting the page's row shows it - but when the row is selected
    // already (Settings, while one of its own pages shows) nothing changes,
    // so the page is shown here too.
    public void Navigate(Type page)
    {
        if (page == typeof(AutoConnectPage) || page == typeof(BluetoothPage))
        {
            OpenSettingsPage(page);
            return;
        }
        string tag = page == typeof(DevicesPage) ? "devices" : page == typeof(SettingsPage) ? "settings" : "synced";
        SelectTag(tag);
        Show(page);
    }

    // From the tray flyout: the window in front, on Synced with the item
    // shown in full.
    public void ShowItem(HistoryCard card)
    {
        Present();
        if (ContentFrame.Content is not SyncedPage) Navigate(typeof(SyncedPage));
        (ContentFrame.Content as SyncedPage)?.Reveal(card);
    }

    // From the tray flyout: the window in front, on Settings.
    public void ShowSettings()
    {
        Present();
        Navigate(typeof(SettingsPage));
    }

    // ---- back -------------------------------------------------------------------

    // Alt+Left, a keyboard's Back key and the mouse's back button, from
    // anywhere in the window: the page showing goes back a step, if it can
    // (IGoesBack).
    private void ListenForBack()
    {
        foreach (var (key, modifiers) in new[] { (VirtualKey.Left, VirtualKeyModifiers.Menu), (VirtualKey.GoBack, VirtualKeyModifiers.None) })
        {
            var accelerator = new KeyboardAccelerator { Key = key, Modifiers = modifiers };
            accelerator.Invoked += (_, e) => e.Handled = GoBack();
            Root.KeyboardAccelerators.Add(accelerator);
        }
        Root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        Root.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, e) =>
        {
            if (e.Handled || !e.GetCurrentPoint(Root).Properties.IsXButton1Pressed) return;
            e.Handled = GoBack();
        }), true);
    }

    private bool GoBack() => ContentFrame.Content is IGoesBack page && page.GoBack();

    // Settings > Auto connect, from anywhere (the pairing view has a button for it).
    public void OpenAutoConnect() => OpenSettingsPage(typeof(AutoConnectPage));

    // One of Settings' own pages (Auto connect, Bluetooth), under the Settings row.
    public void OpenSettingsPage(Type page)
    {
        SelectTag("settings");
        Show(page);
    }

    private void SelectTag(string tag)
    {
        foreach (var item in RootNavigation.MenuItems.Concat(RootNavigation.FooterMenuItems).OfType<NavigationViewItem>())
        {
            if ((item.Tag as string) == tag) RootNavigation.SelectedItem = item;
        }
    }

    // The filter went back to every device by itself (its device was
    // unpaired, or its last item went): the Synced row is the selected one.
    private void FollowDeviceFilter()
    {
        if (NavDeviceItems.DeviceIdOf((RootNavigation.SelectedItem as NavigationViewItem)?.Tag) is not { } selected) return;
        if (selected == host.DeviceFilter) return;
        if (host.IsFiltered && deviceItems.ItemFor(host.DeviceFilter) is { } item) RootNavigation.SelectedItem = item;
        else SelectTag("synced");
    }

    // ---- toasts and dialogs -----------------------------------------------------

    // A short error message at the bottom of the window (ErrorToast).
    public void ToastError(string title, string? message = null) => ErrorToast.Show(ToastHost, title, message);

    public async Task<ContentDialogResult> ShowDialogAsync(ContentDialog dialog)
    {
        dialog.XamlRoot = Root.XamlRoot;
        dialog.RequestedTheme = Root.RequestedTheme;
        openDialog?.Hide();
        openDialog = dialog;
        try
        {
            return await dialog.ShowAsync();
        }
        finally
        {
            if (openDialog == dialog) openDialog = null;
        }
    }

    // "Delete this item?" and the like. True if confirmed.
    public async Task<bool> ConfirmAsync(string title, string? message, string confirmText) =>
        await ShowDialogAsync(Confirmation.Dialog(title, message, confirmText)) == ContentDialogResult.Secondary;

    internal static TextBlock Paragraph(string text) => Confirmation.Paragraph(text);

    // ---- new items -----------------------------------------------------------

    // How many items arrived since the window was last in front: what the
    // notification counts.
    private int unseenArrived;

    // In front: what arrived is on the Synced page, so its notification goes
    // and the count starts over.
    private void OnBroughtToFront()
    {
        unseenArrived = 0;
        notifications.RemoveReceived();
        ShowPendingPairing();
    }

    // Items from another device, while the window isn't in front: a
    // notification, if that is switched on (Settings > General).
    private void OnItemsArrived(IReadOnlyList<HistoryItem> items)
    {
        if (!App.Settings.NotifyReceivedItems || IsInFront) return;
        unseenArrived += items.Count;
        notifications.ShowReceived(items[0], unseenArrived);
    }

    // ---- pairing requests -------------------------------------------------------

    // A request from any device on the network, at any time. In front: a dialog
    // over whatever page is open. Otherwise a notification with Trust and
    // Ignore - the window is not forced up. Never a page of its own.
    private async void OnPairingRequested(PendingPairing pending)
    {
        if (pairingPrompt?.DeviceId == pending.DeviceId) return; // already asking
        if (IsInFront)
        {
            await AskAboutPairingAsync(pending);
            return;
        }
        if (!notifications.Show(pending))
        {
            // No notifications here: bring the window up so it can be answered.
            if (!IsOnScreen) App.Instance.ShowMainWindow();
            await AskAboutPairingAsync(pending);
        }
    }

    // The window came to the front with a request waiting (its notification
    // may have been clicked, or ignored): ask here instead.
    private async void ShowPendingPairing()
    {
        if (pairingPrompt != null) return;
        if (host.Engine.GetPendingPairing() is not { } pending) return;
        await AskAboutPairingAsync(pending);
    }

    private async Task AskAboutPairingAsync(PendingPairing pending)
    {
        if (pairingPrompt?.DeviceId == pending.DeviceId) return;
        // Being asked here, so the notification for it goes.
        notifications.Remove();

        string name = DeviceLabel.Of(pending.DeviceId, pending.Name);
        // The name is whatever that device chose; its fingerprint comes from
        // its id, and it shows the same one for itself (as this PC does in
        // Settings), so a copied name can't pass for a device you know.
        var fingerprint = Paragraph($"Fingerprint: {DeviceLabel.Fingerprint(pending.DeviceId)}");
        fingerprint.Style = (Style)Application.Current.Resources["BodyStrongTextBlockStyle"];
        fingerprint.Margin = new Thickness(0, 12, 0, 0);

        var dialog = new ContentDialog
        {
            Title = $"Pair with {name}?",
            Content = new StackPanel
            {
                Children =
                {
                    Paragraph("Only trust it if you're pairing it now."),
                    fingerprint,
                },
            },
            // Trust or Ignore, and only those: Ignore closes this one request
            // and remembers nothing, so the device can ask again. Blocking is
            // a deliberate act on the Devices page, not something to do by
            // accident from a prompt.
            PrimaryButtonText = "Trust",
            CloseButtonText = "Ignore",
            // Enter doesn't pair by accident.
            DefaultButton = ContentDialogButton.Close,
        };
        pairingPrompt = (pending.DeviceId, dialog);
        var result = await ShowDialogAsync(dialog);
        if (pairingPrompt?.Dialog != dialog)
        {
            return; // resolved elsewhere (OnPairingResolved closed it)
        }
        pairingPrompt = null;

        if (result == ContentDialogResult.Primary)
        {
            // (It may have trusted this PC already, or not yet.) When it
            // works the new device simply shows up on the Devices page.
            if (!host.Engine.AcceptPairing())
                ToastError("That pairing request has gone", "Try again from both devices.");
        }
        else
        {
            host.Engine.RejectPairing();
        }
    }

    private void OnPairingResolved(string deviceId, PairingDecision decision)
    {
        // Settled - here, from the notification, by expiry or by blocking: the
        // dialog and the notification both go.
        notifications.Remove();
        if (pairingPrompt is { } prompt && prompt.DeviceId == deviceId)
        {
            pairingPrompt = null;
            prompt.Dialog.Hide();
        }
    }

    // A button (or the body) of the notification was clicked. Each button names
    // the request it was posted for, and acts only if that is still the one
    // waiting: a stale one can't answer whoever asked next.
    private void OnNotificationAnswered(PairingNotifications.Answer answer, string? deviceId)
    {
        if (answer == PairingNotifications.Answer.Open)
        {
            App.Instance.ShowMainWindow(); // the dialog follows once it is in front
            return;
        }
        if (host.Engine.GetPendingPairing()?.DeviceId != deviceId) return;
        if (answer == PairingNotifications.Answer.Trust) host.Engine.AcceptPairing();
        else host.Engine.RejectPairing();
    }
}
