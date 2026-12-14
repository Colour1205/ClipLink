namespace ClipboardDaemon.Ble;

// The ClipLink GATT service and its two characteristics (docs/ble-wire.md,
// section 1). Every app uses these exact values.
public static class BleUuids
{
    public static readonly Guid Service = Guid.Parse("81060000-e6c4-4609-9a54-2464ab7bfe69");
    // Central to peripheral: Write, and Write Without Response.
    public static readonly Guid Rx = Guid.Parse("81060002-e6c4-4609-9a54-2464ab7bfe69");
    // Peripheral to central: Notify only.
    public static readonly Guid Tx = Guid.Parse("81060003-e6c4-4609-9a54-2464ab7bfe69");
    public static readonly Guid Cccd = Guid.Parse("00002902-0000-1000-8000-00805f9b34fb");

    // The service UUID as an advert carries it: the string's 16 bytes reversed.
    public static byte[] ServiceLittleEndian()
    {
        byte[] bytes = Service.ToByteArray(bigEndian: true);
        Array.Reverse(bytes);
        return bytes;
    }
}
