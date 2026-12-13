namespace ClipboardDaemon.Ble;

// One central connected to this device's GATT server, as packets: its Rx
// writes in, notifications to it alone out (docs/ble-wire.md, section 7).
// Nothing may be sent before the central subscribed to Tx (Subscribed).
public interface IBleServerLink : IBlePacketLink
{
    // Completes when the central has written the Tx CCCD with notify on.
    Task Subscribed { get; }
}

// The BLE peripheral role, as the engine sees it: the ClipLink GATT service
// and its advert. The platform implements it (the app's WinGattServer); tests
// use a fake.
public interface IBlePeripheral
{
    // Whether this adapter can be a peripheral at all.
    bool Supported { get; }

    // A central's first event (an Rx write or its CCCD write): its link, raised
    // before any of its packets, so a handler that attaches at once misses none.
    event Action<IBleServerLink>? CentralArrived;

    // Idempotent. On also restarts an advert the platform stopped.
    void Advertise(bool on);
}
