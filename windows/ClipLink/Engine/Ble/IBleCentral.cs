namespace ClipboardDaemon.Ble;

public enum BleAddressType { Unspecified, Public, Random }

// One ClipLink advert seen by the scanner, with the token from its scan
// response, or null when none came (a tokenless advertiser).
public sealed record BleAdvert(ulong Address, BleAddressType AddressType, byte[]? Token, DateTime SeenAt);

// The BLE central role, as the engine sees it: a scanner filtered on the
// ClipLink service, and a GATT client that connects to one advert. The
// platform implements it (the app's WinBleCentral); tests use a fake.
public interface IBleCentral
{
    event Action<BleAdvert>? AdvertSeen;

    // Both are idempotent. StartScan also restarts a scan the radio stopped.
    void StartScan();
    void StopScan();

    // Connects to the advertiser, discovers the ClipLink service uncached,
    // subscribes to Tx: the link is ready for C1. Throws when that fails.
    Task<IBlePacketLink> ConnectAsync(BleAdvert advert, CancellationToken cancellationToken);
}
