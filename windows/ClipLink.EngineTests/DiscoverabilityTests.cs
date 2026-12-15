using ClipboardDaemon.Engine;
using ClipboardDaemon.Identity;
using Xunit;

namespace ClipLink.EngineTests;

// Discoverability: the stored setting, and the gates a stranger dialling in
// meets while this PC is hidden (Off, or When pairing with the pairing view
// closed). Trusted devices, a shared passcode and what the user starts from
// here are never gated.
public class DiscoverabilityTests
{
    // ---- the store ----

    private static void With(string name, Action<string> test)
    {
        string label = TestData.NewLabel(name);
        try { test(label); }
        finally { TestData.Delete(label); }
    }

    private static string FileOf(string label) => Path.Combine(TestData.Dir, $"discoverability{label}.txt");

    [Fact]
    public void Missing_is_On_and_is_written_down() => With("dsnew", label =>
    {
        var store = new DiscoverabilityStore(label);
        Assert.Equal(Discoverability.On, store.Mode);
        Assert.Equal("on", File.ReadAllText(FileOf(label)));
    });

    [Fact]
    public void A_choice_is_kept_across_a_restart() => With("dskeep", label =>
    {
        new DiscoverabilityStore(label).Set(Discoverability.WhenPairing);
        Assert.Equal(Discoverability.WhenPairing, new DiscoverabilityStore(label).Mode);
        new DiscoverabilityStore(label).Set(Discoverability.Off);
        Assert.Equal(Discoverability.Off, new DiscoverabilityStore(label).Mode);
    });

    [Fact]
    public void An_unknown_word_reads_as_On() => With("dsodd", label =>
    {
        File.WriteAllText(FileOf(label), "sometimes");
        Assert.Equal(Discoverability.On, new DiscoverabilityStore(label).Mode);
    });

    // ---- the gates ----

    // A stranger dials in and completes its side of the handshake.
    private static async Task StrangerDialsIn(TestNode node, string name)
    {
        using var stranger = new RawPeer(name);
        await stranger.ConnectAsync(node);
        await Wait.Quiet();
    }

    [Fact]
    public async Task On_a_stranger_becomes_a_request()
    {
        using var node = new TestNode("dson");
        node.Start();
        using var stranger = new RawPeer("dsonx");
        await stranger.ConnectAsync(node);
        Assert.True(await Wait.Until(() => node.Engine!.GetPendingPairing()?.DeviceId == stranger.Id));
    }

    [Fact]
    public async Task Off_a_stranger_is_dropped_without_a_request()
    {
        using var node = new TestNode("dsoff");
        node.Start().SetDiscoverability(Discoverability.Off);
        bool asked = false;
        node.Engine!.PairingRequested += _ => asked = true;

        await StrangerDialsIn(node, "dsoffx");

        Assert.Null(node.Engine.GetPendingPairing());
        Assert.False(asked);
    }

    [Fact]
    public async Task When_pairing_a_stranger_gets_through_only_while_the_pairing_view_is_open()
    {
        using var node = new TestNode("dswp");
        var engine = node.Start();
        engine.SetDiscoverability(Discoverability.WhenPairing);

        await StrangerDialsIn(node, "dswpx");
        Assert.Null(engine.GetPendingPairing());

        engine.SetPairingScreenOpen(true);
        using var stranger = new RawPeer("dswpy");
        await stranger.ConnectAsync(node);
        Assert.True(await Wait.Until(() => engine.GetPendingPairing()?.DeviceId == stranger.Id));
    }

    [Fact]
    public async Task Turning_hidden_drops_the_waiting_request()
    {
        using var node = new TestNode("dsdrop");
        var engine = node.Start();
        engine.SetDiscoverability(Discoverability.WhenPairing);
        engine.SetPairingScreenOpen(true);
        PairingDecision? resolved = null;
        engine.PairingResolved += (_, decision) => resolved = decision;
        using var stranger = new RawPeer("dsdropx");
        await stranger.ConnectAsync(node);
        Assert.True(await Wait.Until(() => engine.GetPendingPairing() != null));

        engine.SetPairingScreenOpen(false);

        Assert.Null(engine.GetPendingPairing());
        Assert.True(await Wait.Until(() => resolved == PairingDecision.Abandoned));
        // Dropped without a word: nothing tells it to forget this PC.
        await Wait.Quiet();
        Assert.Empty(stranger.Received("unpair"));
    }

    [Fact]
    public async Task Off_still_lets_a_trusted_device_in()
    {
        using var node = new TestNode("dstrust");
        node.Start().SetDiscoverability(Discoverability.Off);
        using var friend = new RawPeer("dstrustx");
        node.Trust(friend.Id);

        await friend.ConnectAsync(node);

        Assert.True(await Wait.Until(() => node.Engine!.GetConnections().Contains(friend.Id)));
    }

    [Fact]
    public async Task Off_still_pairs_by_a_shared_passcode()
    {
        using var hidden = new TestNode("dspass");
        using var other = new TestNode("dspassx");
        hidden.Start().SetDiscoverability(Discoverability.Off);
        other.Start();
        Assert.True(await hidden.Engine!.SetPasscodeAsync("same secret"));
        Assert.True(await other.Engine!.SetPasscodeAsync("same secret"));

        Assert.Equal(PairOutcome.PairedByPasscode, await other.Engine.PairByAddressAsync($"127.0.0.1:{hidden.Port}"));
        Assert.True(await Wait.Until(() => hidden.Engine.GetConnections().Contains(other.Id)));
    }

    [Fact]
    public async Task Off_can_still_ask_another_device_to_pair()
    {
        using var hidden = new TestNode("dsask");
        using var visible = new TestNode("dsaskx");
        hidden.Start().SetDiscoverability(Discoverability.Off);
        visible.Start();

        Assert.Equal(PairOutcome.Pending, await hidden.Engine!.PairByAddressAsync($"127.0.0.1:{visible.Port}"));
        Assert.Equal(visible.Id, hidden.Engine.GetPendingPairing()?.DeviceId);
        Assert.True(await Wait.Until(() => visible.Engine!.GetPendingPairing()?.DeviceId == hidden.Id));
    }
}
