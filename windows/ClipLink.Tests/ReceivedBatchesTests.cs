using System.Text.Json;
using ClipboardDaemon.Storage;
using Xunit;

namespace ClipLink.Tests;

// When a received batch goes on the clipboard, and when it is only kept
// (ReceivedBatches), and how its tag is read and written (BatchTag).
public class ReceivedBatchesTests
{
    private const long Quiet = 10_000;
    private const long MaxWait = 600_000;

    private static ClipboardEntry Member(string id, int index, int count, string type = "text", string device = "dev") =>
        new($"item {index}", type, device, DateTime.UnixEpoch.AddMinutes(index), $"sig-{id}-{index}", Batch: new BatchTag(id, index, count));

    private static ClipboardMark At(uint sequence) => new(sequence, 0);

    private static List<ReceivedBatches.Decision> Decide(ReceivedBatches batches, long now,
        bool changed = false, Func<ClipboardEntry, bool>? kept = null, Func<ClipboardEntry, bool>? bytes = null) =>
        batches.Decide(now, _ => changed, kept ?? (_ => true), bytes ?? (_ => true));

    [Fact]
    public void A_complete_batch_goes_on_at_once_in_index_order()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        Assert.True(batches.Add(Member("a", 1, 2), 0, At(5)));
        Assert.Empty(Decide(batches, 0));
        Assert.True(batches.Add(Member("a", 0, 2), 10, At(5)));

        var decision = Assert.Single(Decide(batches, 10));
        Assert.Equal(ReceivedBatches.Outcome.Apply, decision.Outcome);
        Assert.Equal(new[] { 0, 1 }, decision.Members.Select(member => member.Batch!.Index));
        Assert.True(batches.IsEmpty);
    }

    [Fact]
    public void A_complete_batch_waits_for_bytes_until_the_longest_wait()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        batches.Add(Member("a", 0, 2), 0, At(1));
        batches.Add(Member("a", 1, 2, "file"), 0, At(1));
        Func<ClipboardEntry, bool> onlyText = member => member.Type == "text";

        Assert.Empty(Decide(batches, Quiet * 3, bytes: onlyText));
        var decision = Assert.Single(Decide(batches, MaxWait + 1, bytes: onlyText));
        Assert.Equal(ReceivedBatches.Outcome.Apply, decision.Outcome);
        Assert.Equal("text", Assert.Single(decision.Members).Type);
    }

    [Fact]
    public void A_missing_member_is_given_up_on_after_the_quiet_time()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        batches.Add(Member("a", 0, 3), 0, At(1));
        batches.Add(Member("a", 2, 3), 1000, At(1));
        Assert.Empty(Decide(batches, 1000 + Quiet - 1));
        var decision = Assert.Single(Decide(batches, 1000 + Quiet));
        Assert.Equal(new[] { 0, 2 }, decision.Members.Select(member => member.Batch!.Index));
    }

    [Fact]
    public void Another_write_or_every_member_deleted_keeps_it_off_the_clipboard_and_late_members_too()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        batches.Add(Member("a", 0, 2), 0, At(1));
        Assert.Equal(ReceivedBatches.Outcome.StoreOnly, Assert.Single(Decide(batches, 1, changed: true)).Outcome);
        Assert.False(batches.Add(Member("a", 1, 2), 2, At(1)));

        batches.Add(Member("b", 0, 2), 0, At(1));
        var gone = Assert.Single(Decide(batches, 1, kept: _ => false));
        Assert.Equal(ReceivedBatches.Outcome.StoreOnly, gone.Outcome);
        Assert.Empty(gone.Members);
    }

    [Fact]
    public void Batches_are_told_apart_by_their_maker_and_id()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        batches.Add(Member("same", 0, 2, device: "one"), 0, At(1));
        batches.Add(Member("same", 1, 2, device: "two"), 0, At(1));
        Assert.Empty(Decide(batches, 1));
    }

    [Fact]
    public void A_decision_carries_the_clipboard_as_it_was_when_the_first_member_came()
    {
        var batches = new ReceivedBatches(Quiet, MaxWait);
        batches.Add(Member("a", 0, 2), 0, new ClipboardMark(4, 7));
        batches.Add(Member("a", 1, 2), 5, new ClipboardMark(5, 8));
        ClipboardMark? asked = null;

        var decision = Assert.Single(batches.Decide(5, mark => { asked = mark; return false; }, _ => true, _ => true));

        Assert.Equal(new ClipboardMark(4, 7), asked);
        Assert.Equal(new ClipboardMark(4, 7), decision.Since);
    }

    [Fact]
    public void Only_as_many_of_the_last_items_as_history_keeps_are_tagged()
    {
        var tags = BatchTag.For(30, kept: 25);
        Assert.All(tags.Take(5), Assert.Null);
        Assert.Equal(Enumerable.Range(0, 25), tags.Skip(5).Select(tag => tag!.Index));
        Assert.All(tags.Skip(5), tag => Assert.Equal(25, tag!.Count));
        Assert.All(BatchTag.For(3, kept: 1), Assert.Null);
        Assert.All(BatchTag.For(3, kept: 25), Assert.NotNull);
    }

    [Fact]
    public void Tags_for_one_action_share_an_id_and_count_and_none_for_a_single_item()
    {
        var tags = BatchTag.For(3);
        Assert.Single(tags.Select(tag => tag!.Id).Distinct());
        Assert.Equal(new[] { 0, 1, 2 }, tags.Select(tag => tag!.Index));
        Assert.All(tags, tag => Assert.Equal(3, tag!.Count));
        Assert.Equal(16, Convert.FromBase64String(tags[0]!.Id).Length);
        Assert.Equal(new BatchTag?[] { null }, BatchTag.For(1));
    }

    [Fact]
    public void A_group_of_up_to_100_is_tagged_whole_and_a_larger_one_only_its_last_100()
    {
        var hundred = BatchTag.For(100);
        Assert.Equal(Enumerable.Range(0, 100), hundred.Select(tag => tag!.Index));
        Assert.True(hundred[99]!.IsValid);

        var larger = BatchTag.For(130);
        Assert.All(larger.Take(30), Assert.Null);
        Assert.Equal(Enumerable.Range(0, 100), larger.Skip(30).Select(tag => tag!.Index));
        Assert.All(larger.Skip(30), tag => Assert.Equal(100, tag!.Count));
        Assert.False(new BatchTag("id", 0, 101).IsValid);
    }

    [Fact]
    public void A_tag_is_written_only_when_there_is_one_and_read_back_the_same()
    {
        var plain = new ClipboardEntry("x", "text", "dev", DateTime.UnixEpoch, "sig");
        Assert.DoesNotContain("Batch", JsonSerializer.Serialize(plain));
        var tagged = plain with { Batch = new BatchTag("id", 1, 2) };
        string json = JsonSerializer.Serialize(tagged);
        Assert.Contains("\"Batch\":{\"Id\":\"id\",\"Index\":1,\"Count\":2}", json);
        Assert.Equal(tagged.Batch, JsonSerializer.Deserialize<ClipboardEntry>(json)!.Batch);
    }

    [Theory]
    [InlineData("{\"Id\":\"x\",\"Index\":0,\"Count\":1}")]
    [InlineData("{\"Id\":\"x\",\"Index\":3,\"Count\":3}")]
    [InlineData("{\"Id\":\"x\",\"Index\":0,\"Count\":2.5}")]
    [InlineData("{\"Id\":null,\"Index\":0,\"Count\":2}")]
    [InlineData("{\"Index\":0,\"Count\":2}")]
    [InlineData("true")]
    [InlineData("{\"Id\":\"x\",\"Index\":0,\"Count\":99999999999}")]
    public void A_broken_tag_reads_as_none_and_the_rest_of_the_entry_still_reads(string batchJson)
    {
        string json = $"{{\"Content\":\"x\",\"Type\":\"text\",\"DeviceId\":\"dev\",\"Timestamp\":\"2026-01-01T00:00:00Z\",\"Batch\":{batchJson},\"Signature\":\"sig\"}}";
        var entry = JsonSerializer.Deserialize<ClipboardEntry>(json)!;
        Assert.Null(entry.Batch);
        Assert.Equal("sig", entry.Signature);
    }
}
