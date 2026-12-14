using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.Tests;

// HeadMarks: when a promoted standby may send a delta head, and from where
// (docs/ble-wire.md, section 10.4).
public class HeadMarksTests
{
    private const string Peer = "PEER";
    private readonly object ip = new();
    private readonly object ble = new();

    [Fact]
    public void No_head_sent_means_a_full_head()
    {
        Assert.Null(new HeadMarks().DeltaBase(Peer, 100_000));
    }

    [Fact]
    public void A_head_whose_link_closed_soon_after_counts_as_not_received()
    {
        var marks = new HeadMarks();
        marks.Sent(Peer, ip, seq: 7, nowMs: 1_000);
        marks.Closed(ip, 6_000);
        Assert.Null(marks.DeltaBase(Peer, 60_000));
    }

    [Fact]
    public void A_head_whose_link_stayed_open_long_enough_is_the_base()
    {
        var marks = new HeadMarks();
        marks.Sent(Peer, ip, seq: 7, nowMs: 1_000);
        Assert.Null(marks.DeltaBase(Peer, 1_000 + HeadMarks.HeadSettleMs - 1));
        Assert.Equal(7, marks.DeltaBase(Peer, 1_000 + HeadMarks.HeadSettleMs));
        marks.Closed(ip, 1_000 + HeadMarks.HeadSettleMs);
        Assert.Equal(7, marks.DeltaBase(Peer, 500_000));
    }

    [Fact]
    public void A_newer_head_on_another_link_replaces_the_mark()
    {
        var marks = new HeadMarks();
        marks.Sent(Peer, ip, seq: 7, nowMs: 1_000);
        marks.Sent(Peer, ble, seq: 9, nowMs: 30_000);
        // The old link's close no longer matters; the new head has not settled.
        marks.Closed(ip, 31_000);
        Assert.Null(marks.DeltaBase(Peer, 32_000));
        Assert.Equal(9, marks.DeltaBase(Peer, 30_000 + HeadMarks.HeadSettleMs));
        marks.Closed(ble, 35_000);
        Assert.Null(marks.DeltaBase(Peer, 90_000));
    }

    [Fact]
    public void Forgetting_a_peer_clears_its_mark()
    {
        var marks = new HeadMarks();
        marks.Sent(Peer, ip, seq: 7, nowMs: 1_000);
        marks.Sent("OTHER", ip, seq: 3, nowMs: 1_000);
        marks.Forget(Peer);
        Assert.Null(marks.DeltaBase(Peer, 100_000));
        Assert.Equal(3, marks.DeltaBase("OTHER", 100_000));
    }

    [Fact]
    public void The_settle_time_can_be_set()
    {
        var marks = new HeadMarks(settleMs: 200);
        marks.Sent(Peer, ip, seq: 2, nowMs: 1_000);
        Assert.Equal(2, marks.DeltaBase(Peer, 1_200));
    }
}
