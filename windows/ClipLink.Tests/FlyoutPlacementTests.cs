using Xunit;
using Box = ClipLink.FlyoutPlacement.Box;

namespace ClipLink.Tests;

// Where the tray flyout goes: the corner of the work area by the taskbar.
public class FlyoutPlacementTests
{
    private static readonly Box Screen = new(0, 0, 1920, 1080);

    [Fact]
    public void Above_a_bottom_taskbar_in_the_bottom_right_corner()
    {
        var work = new Box(0, 0, 1920, 1032);
        Assert.Equal(FlyoutPlacement.Edge.Bottom, FlyoutPlacement.TaskbarEdge(Screen, work));
        Assert.Equal(new Box(1920 - 12 - 380, 1032 - 12 - 560, 380, 560), FlyoutPlacement.Place(Screen, work, 1));
    }

    [Fact]
    public void Scaled_to_the_monitor()
    {
        var screen = new Box(0, 0, 3840, 2160);
        var work = new Box(0, 0, 3840, 2064);
        // 150%: 570 x 840 pixels, 18 from the edges.
        Assert.Equal(new Box(3840 - 18 - 570, 2064 - 18 - 840, 570, 840), FlyoutPlacement.Place(screen, work, 1.5));
    }

    [Fact]
    public void Below_a_top_taskbar()
    {
        var work = new Box(0, 48, 1920, 1032);
        Assert.Equal(FlyoutPlacement.Edge.Top, FlyoutPlacement.TaskbarEdge(Screen, work));
        Assert.Equal(new Box(1920 - 12 - 380, 48 + 12, 380, 560), FlyoutPlacement.Place(Screen, work, 1));
    }

    [Fact]
    public void Beside_a_side_taskbar_at_the_bottom()
    {
        var left = new Box(60, 0, 1860, 1080);
        Assert.Equal(FlyoutPlacement.Edge.Left, FlyoutPlacement.TaskbarEdge(Screen, left));
        Assert.Equal(new Box(60 + 12, 1080 - 12 - 560, 380, 560), FlyoutPlacement.Place(Screen, left, 1));

        var right = new Box(0, 0, 1860, 1080);
        Assert.Equal(FlyoutPlacement.Edge.Right, FlyoutPlacement.TaskbarEdge(Screen, right));
        Assert.Equal(new Box(1860 - 12 - 380, 1080 - 12 - 560, 380, 560), FlyoutPlacement.Place(Screen, right, 1));
    }

    [Fact]
    public void On_a_monitor_left_of_the_main_one()
    {
        var screen = new Box(-2048, 0, 2048, 1152);
        var work = new Box(-2048, 0, 2048, 1104);
        Assert.Equal(new Box(-12 - 380, 1104 - 12 - 560, 380, 560), FlyoutPlacement.Place(screen, work, 1));
    }

    [Fact]
    public void Shorter_on_a_small_screen()
    {
        var screen = new Box(0, 0, 1024, 600);
        var work = new Box(0, 0, 1024, 552);
        Assert.Equal(new Box(1024 - 12 - 380, 12, 380, 552 - 24), FlyoutPlacement.Place(screen, work, 1));
    }

    [Fact]
    public void An_auto_hidden_taskbar_counts_as_at_the_bottom()
    {
        Assert.Equal(FlyoutPlacement.Edge.Bottom, FlyoutPlacement.TaskbarEdge(Screen, Screen));
        Assert.Equal(new Box(1920 - 12 - 380, 1080 - 12 - 560, 380, 560), FlyoutPlacement.Place(Screen, Screen, 1));
    }
}
