using Xunit;

namespace ClipLink.Tests;

// When Synced and Devices put their pane beside the list (WideLayout).
public class WideLayoutTests
{
    [Fact]
    public void Side_by_side_from_1000_epx()
    {
        Assert.False(WideLayout.IsWide(999));
        Assert.True(WideLayout.IsWide(1000));
        Assert.True(WideLayout.IsWide(1600));
    }

    [Fact]
    public void The_pane_is_two_fifths_within_bounds()
    {
        Assert.Equal(360, WideLayout.PaneWidth(700));
        Assert.Equal(480, WideLayout.PaneWidth(1200));
        Assert.Equal(560, WideLayout.PaneWidth(2400));
    }

    [Fact]
    public void A_dragged_pane_keeps_its_width_within_bounds()
    {
        Assert.Equal(480, WideLayout.PaneWidth(1200, null));
        Assert.Equal(700, WideLayout.PaneWidth(1600, 700));
        // Never under the readable minimum, never squeezing the list.
        Assert.Equal(320, WideLayout.PaneWidth(1600, 100));
        Assert.Equal(760, WideLayout.PaneWidth(1200, 1100));
        // A page too narrow for both minimums keeps the pane readable.
        Assert.Equal(320, WideLayout.PaneWidth(700, 500));
    }
}
