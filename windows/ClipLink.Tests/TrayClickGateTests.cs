using Xunit;

namespace ClipLink.Tests;

// A single left click on the tray icon (the flyout) told from a double click
// (the window): Windows reports a double click as up, double-click, up.
public class TrayClickGateTests
{
    private const int DoubleClickMs = 500;

    [Fact]
    public void A_single_click_counts_at_once()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        Assert.Equal(TrayClickGate.Click.Single, gate.Up(1000));
    }

    [Fact]
    public void The_up_that_ends_a_double_click_counts_for_nothing()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        Assert.Equal(TrayClickGate.Click.Single, gate.Up(1000));
        Assert.Equal(TrayClickGate.Click.Double, gate.DoubleClick(1200));
        Assert.Equal(TrayClickGate.Click.None, gate.Up(1260));
    }

    [Fact]
    public void The_same_double_click_reported_twice_opens_once()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        gate.Up(1000);
        Assert.Equal(TrayClickGate.Click.Double, gate.DoubleClick(1200));
        Assert.Equal(TrayClickGate.Click.None, gate.DoubleClick(1201));
    }

    [Fact]
    public void A_double_click_whose_last_up_never_came_does_not_eat_a_later_click()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        gate.Up(1000);
        gate.DoubleClick(1200);
        Assert.Equal(TrayClickGate.Click.Single, gate.Up(4000));
    }

    [Fact]
    public void Two_slow_clicks_are_two_single_clicks()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        Assert.Equal(TrayClickGate.Click.Single, gate.Up(1000));
        Assert.Equal(TrayClickGate.Click.Single, gate.Up(2000));
    }

    [Fact]
    public void A_later_double_click_counts_again()
    {
        var gate = new TrayClickGate(DoubleClickMs);
        gate.Up(1000);
        gate.DoubleClick(1200);
        gate.Up(1260);
        gate.Up(3000);
        Assert.Equal(TrayClickGate.Click.Double, gate.DoubleClick(3200));
    }
}
