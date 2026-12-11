using ClipboardDaemon.Engine;
using Xunit;

namespace ClipLink.Tests;

// The rule every Discoverability gate reads - see DiscoverabilityRule.
public class DiscoverabilityRuleTests
{
    [Theory]
    [InlineData(Discoverability.On, false, true)]
    [InlineData(Discoverability.On, true, true)]
    [InlineData(Discoverability.WhenPairing, false, false)]
    [InlineData(Discoverability.WhenPairing, true, true)]
    [InlineData(Discoverability.Off, false, false)]
    [InlineData(Discoverability.Off, true, false)]
    public void Visible_to_strangers(Discoverability mode, bool pairingScreenOpen, bool visible) =>
        Assert.Equal(visible, DiscoverabilityRule.VisibleToStrangers(mode, pairingScreenOpen));

    [Theory]
    // Visible: anyone's beacon is answered, as before the setting.
    [InlineData(true, false, false, true)]
    [InlineData(true, true, false, true)]
    // Hidden: a trusted, unblocked device's only.
    [InlineData(false, false, false, false)]
    [InlineData(false, true, false, true)]
    [InlineData(false, true, true, false)]
    [InlineData(false, false, true, false)]
    public void Who_gets_a_beacon_back(bool visible, bool trusted, bool blocked, bool answered) =>
        Assert.Equal(answered, DiscoverabilityRule.ShouldAnswer(visible, trusted, blocked));
}
