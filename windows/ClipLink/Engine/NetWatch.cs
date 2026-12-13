using System.Net;
using System.Net.NetworkInformation;

namespace ClipboardDaemon.Engine;

// Tells when this PC's IP addresses change (Wi-Fi off, cable out), so an IP
// link whose local address has gone is closed at once rather than after the
// heartbeat watchdog (docs/ble-v2-plan.md, section 3.4, trigger 1). Changed
// runs on a system thread.
internal sealed class NetWatch : IDisposable
{
    private readonly Action changed;

    public NetWatch(Action changed)
    {
        this.changed = changed;
        NetworkChange.NetworkAddressChanged += OnChanged;
    }

    // Every unicast address of an interface that is up.
    public static HashSet<IPAddress> UpAddresses()
    {
        var up = new HashSet<IPAddress>();
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces().Where(nic => nic.OperationalStatus == OperationalStatus.Up))
        {
            foreach (var address in nic.GetIPProperties().UnicastAddresses) up.Add(Plain(address.Address));
        }
        return up;
    }

    // Whether a link's local address is on no interface that is up. Loopback
    // never goes.
    public static bool IsGone(IPAddress local, IReadOnlySet<IPAddress> up)
    {
        var plain = Plain(local);
        return !IPAddress.IsLoopback(plain) && !up.Contains(plain);
    }

    private static IPAddress Plain(IPAddress address) => address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address;

    private void OnChanged(object? sender, EventArgs e)
    {
        try
        {
            changed();
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[net] address change check failed: {ex.GetType().Name}: {ex.Message}");
        }
    }

    public void Dispose() => NetworkChange.NetworkAddressChanged -= OnChanged;
}
