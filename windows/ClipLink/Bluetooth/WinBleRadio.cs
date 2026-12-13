using Windows.Devices.Bluetooth;
using Windows.Devices.Radios;

namespace ClipLink.Bluetooth;

internal enum BleRadioState { On, Off, NoAdapter }

// This PC's Bluetooth radio, for Settings > Bluetooth: whether there is an
// LE adapter, whether it can advertise (the peripheral role phones dial) and
// whether its radio is on, a Changed event while watched, and turning the
// radio on.
internal sealed class WinBleRadio : IDisposable
{
    private Radio? radio;

    private WinBleRadio(Radio? radio, bool peripheral = false)
    {
        this.radio = radio;
        PeripheralSupported = peripheral;
        if (radio != null) radio.StateChanged += OnStateChanged;
    }

    // Raised on a radio thread.
    public event Action? Changed;

    public bool PeripheralSupported { get; }

    public BleRadioState State => radio == null ? BleRadioState.NoAdapter
        : radio.State == RadioState.On ? BleRadioState.On : BleRadioState.Off;

    public static async Task<WinBleRadio> OpenAsync()
    {
        try
        {
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (adapter == null || !adapter.IsLowEnergySupported) return new WinBleRadio(null);
            return new WinBleRadio(await adapter.GetRadioAsync(), adapter.IsPeripheralRoleSupported);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] can't read the radio: {ex.GetType().Name}: {ex.Message}");
            return new WinBleRadio(null);
        }
    }

    // False when Windows won't let the app switch it (the user turns it on
    // in Windows' own settings then).
    public async Task<bool> TurnOnAsync()
    {
        if (radio == null) return false;
        try
        {
            if (await Radio.RequestAccessAsync() != RadioAccessStatus.Allowed) return false;
            return await radio.SetStateAsync(RadioState.On) == RadioAccessStatus.Allowed;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] can't turn the radio on: {ex.GetType().Name}: {ex.Message}");
            return false;
        }
    }

    private void OnStateChanged(Radio sender, object args) => Changed?.Invoke();

    public void Dispose()
    {
        if (radio != null) radio.StateChanged -= OnStateChanged;
        radio = null;
    }
}
