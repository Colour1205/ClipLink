using Xunit;
using static ClipLink.FlyoutNavigation;

namespace ClipLink.Tests;

// Arrow keys in the tray flyout: 3 tiles (0-2), then 4 clips (3-6).
public class FlyoutNavigationTests
{
    [Fact]
    public void Left_and_right_go_along_the_strip()
    {
        Assert.Equal(1, Next(3, 4, 0, Arrow.Right));
        Assert.Null(Next(3, 4, 2, Arrow.Right));
        Assert.Equal(0, Next(3, 4, 1, Arrow.Left));
        Assert.Null(Next(3, 4, 0, Arrow.Left));
    }

    [Fact]
    public void Down_from_the_strip_goes_to_the_first_clip_and_up_from_it_back()
    {
        Assert.Equal(3, Next(3, 4, 1, Arrow.Down));
        Assert.Equal(1, Next(3, 4, 3, Arrow.Up, lastTile: 1));
        Assert.Null(Next(3, 4, 0, Arrow.Up));
    }

    [Fact]
    public void Up_and_down_go_along_the_clips()
    {
        Assert.Equal(4, Next(3, 4, 3, Arrow.Down));
        Assert.Null(Next(3, 4, 6, Arrow.Down));
        Assert.Equal(5, Next(3, 4, 6, Arrow.Up));
        Assert.Null(Next(3, 4, 4, Arrow.Left));
    }

    [Fact]
    public void Without_a_strip_or_clips()
    {
        Assert.Null(Next(0, 2, 0, Arrow.Up));
        Assert.Null(Next(2, 0, 0, Arrow.Down));
        Assert.Null(Next(0, 0, -1, Arrow.Down));
        Assert.Equal(0, Next(0, 2, -1, Arrow.Down));
    }
}
