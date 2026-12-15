using Xunit;

namespace ClipLink.Tests;

// The Synced page's Files & media strip (FilesMedia): pictures and files go
// there, everything else stays a card; a batch with a strip member doesn't stack.
public class FilesMediaTests
{
    private sealed record Item(string Id, string Type, string? Group = null);

    [Fact]
    public void Pictures_and_files_go_in_the_strip()
    {
        Assert.True(FilesMedia.InStrip("image"));
        Assert.True(FilesMedia.InStrip("file"));
        Assert.False(FilesMedia.InStrip("text"));
    }

    [Fact]
    public void Splits_keeping_each_half_in_order()
    {
        var items = new[] { new Item("1", "text"), new Item("2", "image"), new Item("3", "text"), new Item("4", "file") };
        var (media, clips) = FilesMedia.Split(items, i => i.Type);
        Assert.Equal(new[] { "2", "4" }, media.Select(i => i.Id));
        Assert.Equal(new[] { "1", "3" }, clips.Select(i => i.Id));
    }

    [Fact]
    public void Nothing_in_the_strip_when_there_are_no_pictures_or_files()
    {
        var (media, clips) = FilesMedia.Split(new[] { new Item("1", "text") }, i => i.Type);
        Assert.Empty(media);
        Assert.Single(clips);
    }

    [Fact]
    public void Names_the_batches_that_have_a_strip_member()
    {
        var items = new[] { new Item("1", "text", "a"), new Item("2", "image", "a"), new Item("3", "text", "b"), new Item("4", "file"), new Item("5", "file", "") };
        Assert.Equal(new[] { "a" }, FilesMedia.StripGroupIds(items, i => i.Type, i => i.Group));
    }
}
