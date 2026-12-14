using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using ClipboardDaemon.Ble;
using ClipboardDaemon.Identity;
using ClipboardDaemon.Networking;
using ClipLink.Tests;

namespace ClipLink.EngineTests;

// The fake GATT server the engine advertises with: a test hands it a central.
internal sealed class FakePeripheral : IBlePeripheral
{
    private volatile byte[]? token;

    // The token on air now, null when not advertising.
    public byte[]? Token => token;

    public bool Advertising => token != null;

    public volatile bool Connected;

    public bool Supported => true;

    public bool HasCentral => Connected;

    public event Action<IBleServerLink>? CentralArrived;

    public void Advertise(byte[]? token) => this.token = token;

    public void Arrive(IBleServerLink link) => CentralArrived?.Invoke(link);
}

// The engine's end of a central's connection: the peripheral end of a
// MemoryPacketLink pair. Shuffled: received packets come in swapped pairs (a
// lone one after 50 ms), as WriteRequested handlers may complete.
internal sealed class FakeServerLink : IBleServerLink
{
    private readonly MemoryPacketLink inner;
    private readonly object gate = new();
    private byte[]? held;
    private Action<byte[]>? received;

    public FakeServerLink(MemoryPacketLink inner, bool shuffled = false)
    {
        this.inner = inner;
        if (shuffled) inner.PacketReceived += Shuffle;
        else inner.PacketReceived += packet => received?.Invoke(packet);
        inner.Dropped += () => Dropped?.Invoke();
    }

    public TaskCompletionSource SubscribedSource { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public Task Subscribed => SubscribedSource.Task;

    public int Swaps { get; private set; }

    // While over 0, each notification takes this long to be taken: a slow
    // radio, so a test can queue lines behind one in flight.
    public volatile int WriteDelayMs;

    // The inner link's, unless a test set one.
    public int ValueMax
    {
        get => valueMax ?? inner.ValueMax;
        set => valueMax = value;
    }

    private int? valueMax;

    public event Action<byte[]>? PacketReceived
    {
        add => received += value;
        remove => received -= value;
    }

    public event Action? Dropped;

    public Task WriteAsync(ReadOnlyMemory<byte> packet, CancellationToken cancellationToken)
    {
        if (!Subscribed.IsCompletedSuccessfully) throw new IOException("not subscribed");
        int delay = WriteDelayMs;
        if (delay <= 0) return inner.WriteAsync(packet, cancellationToken);
        byte[] copy = packet.ToArray();
        return Task.Delay(delay, cancellationToken).ContinueWith(_ => inner.WriteAsync(copy, CancellationToken.None), TaskScheduler.Default).Unwrap();
    }

    public void Identified() => inner.Identified();

    public void Dispose() => inner.Dispose();

    private void Shuffle(byte[] packet)
    {
        byte[]? first;
        lock (gate)
        {
            first = held;
            held = first == null ? packet : null;
        }
        if (first == null)
        {
            _ = Task.Delay(50).ContinueWith(_ => Release(packet));
            return;
        }
        Swaps++;
        received?.Invoke(packet);
        received?.Invoke(first);
    }

    private void Release(byte[] packet)
    {
        lock (gate)
        {
            if (held != packet) return;
            held = null;
        }
        received?.Invoke(packet);
    }
}

// A phone that can't advertise, dialling this PC as a BLE central: Ident with
// signKey (BleFakes.PhoneKey when not given), checking P1 against the PC's
// key, then the handshake as the dialler, then it listens.
internal sealed class PhoneCentral : IDisposable
{
    private readonly string label = TestData.NewLabel("blecentral");
    private readonly DeviceIdentity identity;
    private readonly List<Envelope> inbox = new();

    public PhoneCentral(RawPeer device) => identity = device.Identity;

    public MemoryPacketLink? Link { get; private set; }
    public FakeServerLink? Server { get; private set; }
    public BleStream? Stream { get; private set; }
    public PeerConnection? Conn { get; private set; }

    // Null for the phone's own handshake caps: this build's.
    public async Task<bool> DialAsync(TestNode node, FakePeripheral peripheral, byte[]? signKey = null, IReadOnlyList<string>? caps = null,
        bool subscribe = true, bool shuffled = false)
    {
        var (central, peripheralEnd) = MemoryPacketLink.Pair();
        Link = central;
        Server = new FakeServerLink(peripheralEnd, shuffled);
        Stream = new BleStream(central);
        peripheral.Arrive(Server);
        if (subscribe) Server.SubscribedSource.SetResult();
        string? who = await CentralIdent.RunAsync(Stream, signKey ?? BleFakes.PhoneKey, [new PeerKey(node.Id, BleFakes.CentralKey)], CancellationToken.None);
        if (who == null) return false;
        var trust = new TrustStore(label);
        trust.Trust(node.Id);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        Conn = await PeerConnection.CreateAsync(new BleLinkTransport(Stream), identity, trust, new PassphraseKeyStore(label), "ble central",
            caps: caps, cancellationToken: timeout.Token);
        if (Conn == null) return false;
        Conn.MessageReceived += text =>
        {
            lock (inbox) inbox.Add(JsonSerializer.Deserialize<Envelope>(text)!);
        };
        _ = Conn.Listen();
        return true;
    }

    public List<Envelope> Received(string type)
    {
        lock (inbox) return inbox.Where(envelope => envelope.Type == type).ToList();
    }

    public List<string> Types()
    {
        lock (inbox) return inbox.Select(envelope => envelope.Type).ToList();
    }

    public bool Got(string type) => Received(type).Count > 0;

    public Task SendAsync(string type, string payload) => Conn!.Send(JsonSerializer.Serialize(new Envelope(type, payload)));

    public void Dispose()
    {
        Conn?.Close();
        TestData.Delete(label);
    }
}

// A TCP relay in front of a node that can stop passing the peer's bytes on:
// the IP link then goes silent at the node while the socket stays open.
internal sealed class SilenceableRelay : IDisposable
{
    private readonly TcpListener listener = new(IPAddress.Loopback, 0);
    private readonly int target;
    private readonly List<TcpClient> clients = new();

    public SilenceableRelay(int target)
    {
        this.target = target;
        listener.Start();
        _ = Task.Run(AcceptLoop);
    }

    public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;

    public volatile bool Silent;

    private async Task AcceptLoop()
    {
        try
        {
            while (true)
            {
                var inbound = await listener.AcceptTcpClientAsync();
                var outbound = new TcpClient();
                await outbound.ConnectAsync(IPAddress.Loopback, target);
                lock (clients) clients.AddRange([inbound, outbound]);
                _ = Pump(inbound.GetStream(), outbound.GetStream(), canSilence: true);
                _ = Pump(outbound.GetStream(), inbound.GetStream(), canSilence: false);
            }
        }
        catch (Exception)
        {
            // stopped
        }
    }

    private async Task Pump(NetworkStream from, NetworkStream to, bool canSilence)
    {
        byte[] buffer = new byte[16 * 1024];
        try
        {
            int read;
            while ((read = await from.ReadAsync(buffer)) > 0)
            {
                if (canSilence && Silent) continue;
                await to.WriteAsync(buffer.AsMemory(0, read));
            }
        }
        catch (Exception)
        {
            // a side closed
        }
    }

    public void Dispose()
    {
        listener.Stop();
        lock (clients) foreach (var client in clients) client.Dispose();
    }
}
