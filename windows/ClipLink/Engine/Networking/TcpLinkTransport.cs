using System.Net;
using System.Net.Sockets;

namespace ClipboardDaemon.Networking;

// A PeerConnection's TCP socket.
public sealed class TcpLinkTransport : ILinkTransport
{
    private readonly TcpClient client;

    public TcpLinkTransport(TcpClient client)
    {
        this.client = client;
        Stream = client.GetStream();
        try
        {
            RemoteAddress = (client.Client.RemoteEndPoint as IPEndPoint)?.Address.ToString();
            LocalAddress = (client.Client.LocalEndPoint as IPEndPoint)?.Address;
        }
        catch (Exception)
        {
            // already closed or disposed - no address to show
        }
    }

    public Stream Stream { get; }

    public LinkTransport Kind => LinkTransport.Tcp;

    public string? RemoteAddress { get; }

    public IPAddress? LocalAddress { get; }

    public bool PeerHungUp()
    {
        try
        {
            var socket = client.Client;
            return socket.Poll(0, SelectMode.SelectRead) && socket.Available == 0;
        }
        catch (Exception ex) when (ex is ObjectDisposedException or SocketException or NullReferenceException)
        {
            return true; // closed here already
        }
    }

    public void Close() => client.Close();
}
