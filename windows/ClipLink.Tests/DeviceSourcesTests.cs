using Xunit;
using Known = ClipLink.DeviceSources.Known;

namespace ClipLink.Tests;

// The devices the Synced page can be narrowed to (the sidebar's rows), and the
// narrowed list: the same rules as the HarmonyOS app's DeviceSources.ets.
public class DeviceSourcesTests
{
    private sealed record Clip(string Id, string DeviceId);

    private static Known Paired(string id, string? name = null) => new(id, name, true);

    private static string Join(IEnumerable<string> ids) => string.Join(",", ids);

    [Fact]
    public void Lists_all_then_this_device_then_paired_and_listed_devices()
    {
        var sources = DeviceSources.Of(new[] { "own", "stranger", "pc" }, "own", new[] { Paired("pc", "Desk PC"), Paired("tab", "Tablet") });
        Assert.Equal(",own,pc,tab,stranger", Join(sources));
    }

    [Fact]
    public void Leaves_this_device_out_when_it_made_nothing()
    {
        Assert.Equal(",pc", Join(DeviceSources.Of(new[] { "pc" }, "own", new[] { Paired("pc") })));
    }

    [Fact]
    public void Leaves_an_unpaired_device_without_items_out()
    {
        var known = new[] { new Known("gone", "Old", false), Paired("pc") };
        Assert.Equal(",pc", Join(DeviceSources.Of(Array.Empty<string>(), "own", known)));
    }

    [Fact]
    public void Orders_paired_by_name_named_first_then_by_id()
    {
        var known = new[] { Paired("z1"), Paired("k2", "beta"), Paired("k1", "Alpha"), Paired("a9") };
        Assert.Equal(",k1,k2,a9,z1", Join(DeviceSources.Of(Array.Empty<string>(), "own", known)));
    }

    [Fact]
    public void Keeps_its_order_whatever_order_the_items_arrive_in()
    {
        var known = new[] { Paired("pc", "PC"), Paired("phone", "Phone") };
        Assert.Equal(Join(DeviceSources.Of(new[] { "phone", "pc" }, "own", known)), Join(DeviceSources.Of(new[] { "pc", "phone" }, "own", known)));
    }

    [Fact]
    public void Lists_a_device_once_when_it_is_both_paired_and_listed()
    {
        Assert.Equal(",pc", Join(DeviceSources.Of(new[] { "pc", "pc" }, "own", new[] { Paired("pc"), Paired("pc") })));
    }

    [Fact]
    public void A_paired_record_wins_over_an_unpaired_one()
    {
        var known = new[] { new Known("b", null, false), Paired("b", "B"), Paired("a") };
        // b is paired and named: before the unnamed a.
        Assert.Equal(",b,a", Join(DeviceSources.Of(new[] { "b" }, "own", known)));
    }

    [Fact]
    public void Offers_a_choice_only_with_two_devices_or_more()
    {
        Assert.False(DeviceSources.OffersChoice(new[] { DeviceSources.AllDevices }));
        Assert.False(DeviceSources.OffersChoice(new[] { DeviceSources.AllDevices, "own" }));
        Assert.True(DeviceSources.OffersChoice(new[] { DeviceSources.AllDevices, "own", "pc" }));
    }

    [Fact]
    public void Falls_back_to_all_when_the_device_is_no_longer_a_source()
    {
        Assert.Equal("pc", DeviceSources.Resolve("pc", new[] { DeviceSources.AllDevices, "pc" }));
        Assert.Equal(DeviceSources.AllDevices, DeviceSources.Resolve("pc", new[] { DeviceSources.AllDevices, "own" }));
        Assert.Equal(DeviceSources.AllDevices, DeviceSources.Resolve(DeviceSources.AllDevices, new[] { DeviceSources.AllDevices }));
    }

    [Fact]
    public void Filters_by_device_keeping_the_order()
    {
        var items = new[] { new Clip("1", "pc"), new Clip("2", "own"), new Clip("3", "pc") };
        Assert.Equal("1,3", Join(DeviceSources.Filter(items, c => c.DeviceId, "pc").Select(c => c.Id)));
        Assert.Same(items, DeviceSources.Filter(items, c => c.DeviceId, DeviceSources.AllDevices));
    }
}
