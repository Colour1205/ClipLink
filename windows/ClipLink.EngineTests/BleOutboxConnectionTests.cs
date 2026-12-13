using System.Net;
using System.Net.Sockets;
using System.Text;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.EngineTests;

// A connection whose link is BLE writes through its two-lane outbox (see
// LinkOutbox): every line still arrives and decrypts, and a live line never
// waits behind history queued before it. The link here is loopback TCP; only
// the connection's policy says BLE.
public class BleOutboxConnectionTests
{
    private sealed class Side : IDisposable
    {
        public readonly string Label;
        public readonly DeviceIdentity Identity;

        public Side(string name)
        {
            Label = TestData.NewLabel(name);
            Identity = new DeviceIdentity(Label);
        }

        public Task<PeerConnection?> Handshake(TcpClient client, Side other, LinkPolicy link)
        {
            var trust = new TrustStore(Label);
            trust.Trust(other.Identity.GetPublicKey());
            return PeerConnection.CreateAsync(client, Identity, trust, new PassphraseKeyStore(Label), link: link);
        }

        public void Dispose() => TestData.Delete(Label);
    }

    [Fact]
    public async Task Live_lines_go_before_history_queued_ahead_of_them()
    {
        using var central = new Side("blec");
        using var peripheral = new Side("blep");
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var dialled = new TcpClient();
        var connecting = dialled.ConnectAsync(IPAddress.Loopback, ((IPEndPoint)listener.LocalEndpoint).Port);
        var accepted = await listener.AcceptTcpClientAsync();
        await connecting;
        listener.Stop();

        var rate = new LinkRate();
        var pair = await Task.WhenAll(
            central.Handshake(dialled, peripheral, LinkPolicy.Ble(rate)),
            peripheral.Handshake(accepted, central, LinkPolicy.Tcp));
        var sender = pair[0]!;
        var receiver = pair[1]!;
        Assert.Equal(LinkTransport.Ble, sender.Link.Transport);

        var received = new List<string>();
        var all = new TaskCompletionSource();
        receiver.MessageReceived += text =>
        {
            lock (received)
            {
                received.Add(text.Length > 16 ? text[..16] : text);
                if (received.Count == 4) all.TrySetResult();
            }
        };
        _ = receiver.Listen();

        string big = new('h', 200_000);
        var sends = new[]
        {
            sender.Send(Encoding.UTF8.GetBytes("h1" + big), OutboxLane.History),
            sender.Send(Encoding.UTF8.GetBytes("h2" + big), OutboxLane.History),
            sender.Send(Encoding.UTF8.GetBytes("h3" + big), OutboxLane.History),
            sender.Send(Encoding.UTF8.GetBytes("live"), OutboxLane.Live),
        };
        await Task.WhenAll(sends).WaitAsync(TimeSpan.FromSeconds(10));
        await all.Task.WaitAsync(TimeSpan.FromSeconds(10));

        var order = received.Select(text => text[..2]).ToList();
        Assert.Equal(new[] { "h1", "h2", "h3", "li" }.Order(), order.Order());
        // At most the line already in flight goes first.
        Assert.True(order.IndexOf("li") <= 1, string.Join(",", order));
        Assert.NotNull(rate.BytesPerSecond);

        sender.Close();
        receiver.Close();
    }
}
