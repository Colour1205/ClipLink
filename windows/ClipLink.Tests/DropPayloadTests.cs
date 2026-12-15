using Xunit;
using static ClipLink.DropPayload;

namespace ClipLink.Tests;

// What something dropped on ClipLink is sent as.
public class DropPayloadTests
{
    private static Offer Files(params Item[] items) => new(items, false, false, false);

    [Fact]
    public void Files_go_as_files_before_a_picture_or_text()
    {
        var offer = new Offer(new[] { new Item("a.txt", @"C:\a.txt", true) }, Bitmap: true, Text: true, WebLink: false);
        Assert.Equal(Kind.Files, Pick(offer));
    }

    [Fact]
    public void A_picture_goes_as_a_picture_before_text()
    {
        Assert.Equal(Kind.Picture, Pick(new Offer(null, Bitmap: true, Text: true, WebLink: false)));
    }

    [Fact]
    public void Text_or_a_link_goes_as_text()
    {
        Assert.Equal(Kind.Text, Pick(new Offer(null, false, Text: true, WebLink: false)));
        Assert.Equal(Kind.Text, Pick(new Offer(null, false, false, WebLink: true)));
    }

    [Fact]
    public void A_browser_link_shortcut_goes_as_the_link()
    {
        var offer = new Offer(new[] { new Item("Page title.url", null, true) }, false, Text: true, WebLink: true);
        Assert.Equal(Kind.Text, Pick(offer));
        // Not a shortcut that is a real file, nor one with nothing else to send.
        Assert.Equal(Kind.Files, Pick(new Offer(new[] { new Item("Saved.url", @"C:\Saved.url", true) }, false, true, true)));
        Assert.Equal(Kind.Files, Pick(Files(new Item("Page title.url", null, true))));
    }

    [Fact]
    public void Nothing_to_take_is_nothing_to_send()
    {
        Assert.False(CanTake(new Offer(null, false, false, false)));
        Assert.True(CanTake(new Offer(Array.Empty<Item>(), false, false, false)));
        Assert.Equal(Kind.Nothing, Pick(new Offer(Array.Empty<Item>(), false, false, false)));
    }

    [Fact]
    public void Files_without_a_path_are_copied_out_and_such_folders_skipped()
    {
        var items = new[]
        {
            new Item("a.txt", @"C:\a.txt", true),
            new Item("mail.pdf", null, true),
            new Item("Photos", null, false),
            new Item("Docs", @"C:\Docs", false),
        };
        var files = SplitFiles(items);
        Assert.Equal(new[] { @"C:\a.txt", @"C:\Docs" }, files.Paths);
        Assert.Equal(new[] { 1 }, files.ToCopy);
        Assert.Equal(new[] { "Photos" }, files.Folders);
    }
}
