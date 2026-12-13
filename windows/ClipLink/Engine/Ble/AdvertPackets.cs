namespace ClipboardDaemon.Ble;

// The advert's bytes (docs/ble-wire.md, section 2): the primary packet with the
// flags and the service UUID, and the scan response with the token as 128-bit
// service data. Windows hands a scanner the 0x21 section's data, the service
// UUID (little-endian) followed by the token; TokenFromServiceData reads that.
public static class AdvertPackets
{
    public const byte ServiceData128Type = 0x21;
    private const byte Flags = 0x06;
    private const byte CompleteService128Type = 0x07;

    public static byte[] Primary()
    {
        byte[] uuid = BleUuids.ServiceLittleEndian();
        return [0x02, 0x01, Flags, (byte)(uuid.Length + 1), CompleteService128Type, .. uuid];
    }

    public static byte[] ScanResponse(ReadOnlySpan<byte> token)
    {
        byte[] uuid = BleUuids.ServiceLittleEndian();
        return [(byte)(1 + uuid.Length + token.Length), ServiceData128Type, .. uuid, .. token];
    }

    // The token in a 0x21 section's data, or null when it is not the ClipLink
    // UUID followed by exactly 6 bytes (a tokenless advert).
    public static byte[]? TokenFromServiceData(ReadOnlySpan<byte> data)
    {
        byte[] uuid = BleUuids.ServiceLittleEndian();
        if (data.Length != uuid.Length + AdvertToken.Length || !data[..uuid.Length].SequenceEqual(uuid)) return null;
        return data[uuid.Length..].ToArray();
    }
}
