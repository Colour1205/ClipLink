namespace ClipLink;

// What only a Debug build (dotnet publish -c Debug, the test installer) does
// differently. Release builds: all false.
internal static class DebugBuild
{
    // No IP peer links: devices link over Bluetooth only, for field-testing
    // the BLE fallback without turning Wi-Fi off (see IpLinkGate).
#if DEBUG
    public const bool BluetoothOnly = true;
#else
    public const bool BluetoothOnly = false;
#endif
}
