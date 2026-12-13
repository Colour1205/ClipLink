using ClipboardDaemon.Networking;

namespace ClipboardDaemon.Ble;

// A PeerConnection's BLE link: the stream after Ident. No address: nothing a
// BLE link carries reaches the trust store's address field.
public sealed class BleLinkTransport : ILinkTransport
{
    private readonly BleStream stream;

    public BleLinkTransport(BleStream stream) => this.stream = stream;

    public Stream Stream => stream;

    public LinkTransport Kind => LinkTransport.Ble;

    public string? RemoteAddress => null;

    public System.Net.IPAddress? LocalAddress => null;

    public bool PeerHungUp() => stream.HasEnded;

    public void Close() => stream.Close(CloseReason.Normal);
}
