using Microsoft.Win32;
using Windows.Devices.Radios;

namespace ClipLink.Bluetooth;

// The events known to take a GATT advert off air while Windows keeps
// reporting it Aborted, as it does for one that works: the Bluetooth radio
// turning on again, and the PC resuming from sleep. Raises Reset for each,
// on a system thread.
internal sealed class AdvertResets : IDisposable
{
    private readonly object gate = new();
    private Radio? radio;

    public AdvertResets() => SystemEvents.PowerModeChanged += OnPowerModeChanged;

    public event Action<string>? Reset;

    // The adapter's radio; replaces the one watched before.
    public void Watch(Radio? next)
    {
        Radio? old;
        lock (gate)
        {
            old = radio;
            radio = next;
        }
        if (old != null) old.StateChanged -= OnRadioStateChanged;
        if (next != null) next.StateChanged += OnRadioStateChanged;
    }

    public void Dispose()
    {
        SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        Watch(null);
    }

    private void OnRadioStateChanged(Radio sender, object args)
    {
        if (sender.State == RadioState.On) Reset?.Invoke("radio on");
    }

    private void OnPowerModeChanged(object sender, PowerModeChangedEventArgs args)
    {
        if (args.Mode == PowerModes.Resume) Reset?.Invoke("resume");
    }
}
