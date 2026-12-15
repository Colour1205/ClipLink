using System.Net;
using ClipboardDaemon.Networking;
using Xunit;

namespace ClipLink.Tests;

// The unicast answer to a heard beacon: once per sender per gap.
public class BeaconRepliesTests
{
    private static readonly IPAddress Phone = IPAddress.Parse("192.168.2.104");
    private static readonly IPAddress Other = IPAddress.Parse("192.168.2.30");

    [Fact]
    public void Answers_once_per_gap()
    {
        var replies = new BeaconReplies();
        Assert.True(replies.ShouldReply(Phone, 1000));
        Assert.False(replies.ShouldReply(Phone, 1000 + BeaconReplies.ReplyGapMs - 1));
        Assert.True(replies.ShouldReply(Phone, 1000 + BeaconReplies.ReplyGapMs));
    }

    [Fact]
    public void Senders_are_separate()
    {
        var replies = new BeaconReplies();
        Assert.True(replies.ShouldReply(Phone, 0));
        Assert.True(replies.ShouldReply(Other, 0));
        Assert.False(replies.ShouldReply(Phone, 5));
    }

    [Fact]
    public void Stays_bounded_and_still_answers_new_senders()
    {
        var replies = new BeaconReplies();
        for (int i = 0; i < 64; i++) Assert.True(replies.ShouldReply(IPAddress.Parse($"10.0.1.{i}"), 0));
        Assert.True(replies.ShouldReply(IPAddress.Parse("10.0.2.1"), 0));
    }
}
