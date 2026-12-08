using QRCoder;

namespace ClipLink;

// What the pairing view shows of this PC: its QR code, and the addresses to
// type on another device instead.
internal static class PairingCode
{
    // QRCoder's PNG writer needs no System.Drawing. Error correction M, as
    // on Android: the payload is long, and Q's denser code is harder for a
    // phone to read off a screen.
    public static byte[] MakeQr(string payload)
    {
        using var generator = new QRCodeGenerator();
        using var data = generator.CreateQrCode(payload, QRCodeGenerator.ECCLevel.M);
        return new PngByteQRCode(data).GetGraphic(8);
    }

    // This PC's IPv4 addresses on the networks it's really on: adapters that
    // are up and have a default gateway (so not Hyper-V/WSL's internal
    // switches or the loopback), link-local ones left out.
    public static List<string> LanAddresses()
    {
        var found = new List<string>();
        try
        {
            foreach (var nic in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                if (nic.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up
                    || nic.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
                var ip = nic.GetIPProperties();
                if (!ip.GatewayAddresses.Any(g => g.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork
                    && !g.Address.Equals(System.Net.IPAddress.Any))) continue;
                foreach (var unicast in ip.UnicastAddresses)
                {
                    var address = unicast.Address;
                    if (address.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork) continue;
                    byte[] b = address.GetAddressBytes();
                    if (b[0] == 169 && b[1] == 254) continue;
                    string text = address.ToString();
                    if (!found.Contains(text)) found.Add(text);
                }
            }
        }
        catch (System.Net.NetworkInformation.NetworkInformationException ex)
        {
            Console.WriteLine($"[app] couldn't list this PC's addresses: {ex.Message}");
        }
        return found;
    }
}
