namespace ClipboardDaemon.Networking;

// The byte stream one PeerConnection runs over: a TCP socket (TcpLinkTransport)
// or a BLE GATT link (Ble/BleLinkTransport). The handshake and the AES-GCM
// lines are the same bytes on either.
public interface ILinkTransport
{
    Stream Stream { get; }

    LinkTransport Kind { get; }

    // The peer's IP address, for the Devices list; null on BLE, which never
    // stores an address.
    string? RemoteAddress { get; }

    // This side's IP address on the link, to tell which network it runs
    // over (NetWatch); null on BLE.
    System.Net.IPAddress? LocalAddress { get; }

    // Whether the other end has closed, found without reading.
    bool PeerHungUp();

    void Close();
}
