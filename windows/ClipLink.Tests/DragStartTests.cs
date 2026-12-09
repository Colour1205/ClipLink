using Xunit;

namespace ClipLink.Tests;

// When a press on an item becomes dragging it out (DragStart).
public class DragStartTests
{
    [Fact]
    public void A_press_that_stays_put_is_not_a_drag()
    {
        Assert.False(DragStart.HasMoved(100, 100, 100, 100));
        Assert.False(DragStart.HasMoved(100, 100, 105.9, 94.1));
    }

    [Fact]
    public void Far_enough_either_way_is_a_drag()
    {
        Assert.True(DragStart.HasMoved(100, 100, 106, 100));
        Assert.True(DragStart.HasMoved(100, 100, 100, 94));
        Assert.True(DragStart.HasMoved(100, 100, 40, 300));
    }
}
