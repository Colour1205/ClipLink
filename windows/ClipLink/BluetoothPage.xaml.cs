using ClipLink.Bluetooth;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace ClipLink;

// Settings > Bluetooth: the switch for the BLE fallback (AppSettings.Bluetooth,
// passed on to the engine at once), and the radio's state as an icon - off,
// with a button that turns it on, no LE adapter at all, with the switch
// disabled, or an adapter that can't advertise. Followed live while the page shows.
public sealed partial class BluetoothPage : Page, IGoesBack
{
    private readonly EngineHost host = App.Host;
    private WinBleRadio? radio;
    private bool loadingToggle;

    public BluetoothPage()
    {
        InitializeComponent();
        Title.ItemsSource = new[] { "Settings", "Bluetooth" };
        WheelScroll.Attach(Scroller);
        Header.Attach(Scroller);
        Loaded += async (_, _) =>
        {
            ShowSwitch();
            radio = await WinBleRadio.OpenAsync();
            if (!IsLoaded)
            {
                radio.Dispose();
                return;
            }
            radio.Changed += OnRadioChanged;
            ShowRadio();
        };
        Unloaded += (_, _) =>
        {
            radio?.Dispose();
            radio = null;
        };
    }

    private void ShowSwitch()
    {
        loadingToggle = true;
        BluetoothToggle.IsOn = App.Settings.Bluetooth;
        loadingToggle = false;
    }

    private void ShowRadio()
    {
        var state = radio?.State ?? BleRadioState.On;
        RadioOffIcon.Visibility = TurnOnButton.Visibility = state == BleRadioState.Off ? Visibility.Visible : Visibility.Collapsed;
        NoAdapterIcon.Visibility = state == BleRadioState.NoAdapter ? Visibility.Visible : Visibility.Collapsed;
        NoPeripheralIcon.Visibility = state != BleRadioState.NoAdapter && radio?.PeripheralSupported == false ? Visibility.Visible : Visibility.Collapsed;
        BluetoothToggle.IsEnabled = state != BleRadioState.NoAdapter;
    }

    private void OnRadioChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        if (radio != null) ShowRadio();
    });

    private void BluetoothToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (loadingToggle) return;
        bool on = BluetoothToggle.IsOn;
        App.Settings.Bluetooth = on;
        App.Settings.Save();
        host.Engine.SetBluetooth(on);
    }

    // Windows may refuse an app the switch: its own Bluetooth settings then.
    private async void TurnOn_Click(object sender, RoutedEventArgs e)
    {
        if (radio == null) return;
        TurnOnButton.IsEnabled = false;
        try
        {
            if (!await radio.TurnOnAsync()) await Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:bluetooth"));
        }
        finally
        {
            TurnOnButton.IsEnabled = true;
            if (radio != null) ShowRadio();
        }
    }

    // The breadcrumb's "Settings", Escape, Alt+Left or the mouse's back button.
    public bool GoBack()
    {
        App.MainAppWindow.Navigate(typeof(SettingsPage));
        return true;
    }

    private void Title_ItemClicked(BreadcrumbBar sender, BreadcrumbBarItemClickedEventArgs args)
    {
        if (args.Index == 0) GoBack();
    }

    private void Back_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = GoBack();
    }
}
