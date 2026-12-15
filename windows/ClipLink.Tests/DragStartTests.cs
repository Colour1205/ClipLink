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

// Who drags at once, and when a finger drags rather than scrolls.
public class DragStartPointerTests
{
    [Fact]
    public void Mouse_and_pen_drag_at_once()
    {
        Assert.True(DragStart.Drags(DragStart.Pointer.Mouse, TimeSpan.Zero));
        Assert.True(DragStart.Drags(DragStart.Pointer.Pen, TimeSpan.Zero));
    }

    [Fact]
    public void A_finger_that_moves_straight_away_scrolls()
    {
        Assert.False(DragStart.Drags(DragStart.Pointer.Touch, TimeSpan.Zero));
        Assert.False(DragStart.Drags(DragStart.Pointer.Touch, DragStart.TouchHold - TimeSpan.FromMilliseconds(1)));
    }

    [Fact]
    public void A_finger_held_still_first_drags()
    {
        Assert.True(DragStart.Drags(DragStart.Pointer.Touch, DragStart.TouchHold));
        Assert.True(DragStart.Drags(DragStart.Pointer.Touch, TimeSpan.FromSeconds(3)));
    }
}
