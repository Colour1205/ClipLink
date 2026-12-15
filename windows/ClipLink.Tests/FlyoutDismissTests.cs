using Xunit;

namespace ClipLink.Tests;

// When the tray flyout goes away after it stops being the active window.
public class FlyoutDismissTests
{
    [Fact]
    public void Without_a_click_it_goes_at_once()
    {
        Assert.True(new FlyoutDismiss().Deactivated(buttonDown: false));
    }

    [Fact]
    public void After_a_click_elsewhere_it_goes_when_the_button_is_let_go()
    {
        var dismiss = new FlyoutDismiss();
        Assert.False(dismiss.Deactivated(buttonDown: true));
        Assert.False(dismiss.Poll(buttonDown: true));
        Assert.True(dismiss.Poll(buttonDown: false));
        Assert.False(dismiss.IsWatching);
    }

    [Fact]
    public void A_drag_that_comes_over_it_keeps_it_for_the_drop_and_the_next_click_elsewhere_closes_it()
    {
        var dismiss = new FlyoutDismiss();
        dismiss.Deactivated(buttonDown: true);
        dismiss.DragOver();
        Assert.False(dismiss.Poll(buttonDown: false)); // dropped on it
        Assert.False(dismiss.Poll(buttonDown: false));
        Assert.False(dismiss.Poll(buttonDown: true)); // a click elsewhere
        Assert.True(dismiss.Poll(buttonDown: false));
    }

    [Fact]
    public void Shown_active_again_there_is_nothing_to_watch()
    {
        var dismiss = new FlyoutDismiss();
        dismiss.Deactivated(buttonDown: true);
        dismiss.Reset();
        Assert.False(dismiss.Poll(buttonDown: false));
        Assert.False(dismiss.IsWatching);
    }

    [Fact]
    public void Shown_without_the_front_it_goes_after_the_next_click_elsewhere()
    {
        var dismiss = new FlyoutDismiss();
        Assert.True(dismiss.ShownInactive());
        Assert.False(dismiss.Poll(buttonDown: false));
        Assert.False(dismiss.Poll(buttonDown: true));
        Assert.True(dismiss.Poll(buttonDown: false));
    }
}
