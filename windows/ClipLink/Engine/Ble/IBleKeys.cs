namespace ClipboardDaemon.Ble;

// The BLE keys (docs/ble-wire.md, section 3): this device's key in use, for
// its Ident MAC, and each trusted peer's keys, current then previous, for
// tokens and Ident. Null and empty mean BLE isn't set up with that device yet.
public interface IBleKeys
{
    byte[]? KeyInUse { get; }

    IReadOnlyList<byte[]> KeysOf(string peerId);
}

// No keys at all: nothing is ever a BLE candidate.
public sealed class NoBleKeys : IBleKeys
{
    public static readonly NoBleKeys Instance = new();

    public byte[]? KeyInUse => null;

    public IReadOnlyList<byte[]> KeysOf(string peerId) => Array.Empty<byte[]>();
}
