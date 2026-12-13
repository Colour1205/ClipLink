using ClipboardDaemon.Ble;

namespace ClipboardDaemon.Engine;

// The BLE peripheral side (docs/ble-v2-plan.md, section 2): this PC
// advertises the ClipLink service and phones dial it, since many phones can't
// put an advert on air. It advertises while the Bluetooth switch is on, this
// PC has a key in use and a trusted, unblocked device has BLE keys. A central
// that arrives runs Ident as the peripheral, then the ordinary handshake
// (strangers refused, the device must be the one Ident found), and its link
// registers like any other: into the map, or parked beside IP as the standby.
public sealed partial class ClipLinkEngine
{
    private void AdvertiseTick(IBlePeripheral peripheral)
    {
        bool want = WantsAdvert();
        peripheral.Advertise(want);
        bleTrace.Changed("advert", $"advert={Flag(want)}{(peripheral.Supported ? "" : " (no peripheral role)")}");
    }

    private bool WantsAdvert()
    {
        if (!bleOn || BleKeys.KeyInUse == null) return false;
        var keys = BleKeys;
        return trustStore.GetAllTrustedDevices()
            .Any(device => !blockStore.IsBlocked(device.PublicKey) && keys.KeysOf(device.PublicKey).Count > 0);
    }

    // On the platform's thread: the stream attaches at once, so none of the
    // central's packets is missed; the rest runs off it.
    private void OnCentralArrived(IBleServerLink link)
    {
        try
        {
            var stream = new BleStream(link);
            _ = Task.Run(() => ServeCentral(link, stream));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] couldn't take a central: {ex.GetType().Name}: {ex.Message}");
            link.Dispose();
        }
    }

    // Whatever goes wrong, the stream is closed unless the handshake handed it on.
    private async Task ServeCentral(IBleServerLink link, BleStream stream)
    {
        bool handedOff = false;
        try
        {
            if (stopping.IsCancellationRequested || !bleOn || BleKeys.KeyInUse is not { } ownKey) return;
            var peerKeys = TrustedPeerKeys();
            if (peerKeys.Count == 0) return;
            string? peer = await PeripheralIdent.RunAsync(stream, link.Subscribed, ownKey, peerKeys, stopping.Token);
            if (peer == null)
            {
                Console.WriteLine("[ble] a central failed Ident");
                stream.Close(CloseReason.Ident);
                return;
            }
            BleTrace.Line($"Ident ok {DeviceLabel.ShortId(peer)} (central)");
            link.Identified();
            handedOff = await HandshakeBle(stream, peer);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[ble] serving a central failed: {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            if (!handedOff) stream.Close(CloseReason.Normal);
        }
    }
}
