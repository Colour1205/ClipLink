using Xunit;

namespace ClipLink.Tests;

// What a Synced item dragged out of ClipLink carries (DragContents).
public class DragContentTests
{
    [Fact]
    public void A_text_carries_its_text()
    {
        Assert.Equal(DragContent.Text, DragContents.For("Meet at 6:30", isLink: false, canOpen: false, showsPicture: false));
    }

    [Fact]
    public void A_link_that_is_a_web_address_carries_it_as_a_link_too()
    {
        Assert.Equal(DragContent.Text | DragContent.WebLink,
            DragContents.For(" https://example.com/a ", isLink: true, canOpen: false, showsPicture: false));
        Assert.Equal(DragContent.Text, DragContents.For("not a link", isLink: true, canOpen: false, showsPicture: false));
    }

    [Fact]
    public void A_file_carries_the_stored_file_and_a_picture_the_picture_too()
    {
        Assert.Equal(DragContent.File, DragContents.For(null, isLink: false, canOpen: true, showsPicture: false));
        Assert.Equal(DragContent.File | DragContent.Bitmap, DragContents.For(null, isLink: false, canOpen: true, showsPicture: true));
    }

    [Fact]
    public void A_file_that_has_not_arrived_carries_nothing()
    {
        Assert.Equal(DragContent.None, DragContents.For(null, isLink: false, canOpen: false, showsPicture: false));
    }
}
