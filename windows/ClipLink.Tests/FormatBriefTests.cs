using System.Globalization;
using Xunit;

namespace ClipLink.Tests;

// The short time on a narrow grid card (Format.Brief): the date or the
// time, never both, so it stays on one line.
public class FormatBriefTests
{
    // Local noon today, so the cases below don't cross midnight.
    private static readonly DateTime Now = DateTime.Today.AddHours(12).ToUniversalTime();

    [Fact]
    public void Recent_ones_are_relative()
    {
        Assert.Equal("Just now", Format.Brief(Now.AddSeconds(-20), Now));
        Assert.Equal("5 min ago", Format.Brief(Now.AddMinutes(-5), Now));
        Assert.Equal("3 hr ago", Format.Brief(Now.AddHours(-3), Now));
    }

    [Fact]
    public void Earlier_today_is_the_time_only()
    {
        DateTime at = Now.AddHours(-7);
        Assert.Equal(at.ToLocalTime().ToString("t", CultureInfo.CurrentCulture), Format.Brief(at, Now));
    }

    [Fact]
    public void Yesterday_has_no_time() =>
        Assert.Equal("Yesterday", Format.Brief(Now.AddDays(-1), Now));

    [Fact]
    public void Older_ones_are_the_short_date()
    {
        var culture = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo("en-US");
            DateTime now = new DateTime(2026, 12, 8, 12, 0, 0, DateTimeKind.Local).ToUniversalTime();
            Assert.Equal("Dec 1", Format.Brief(new DateTime(2026, 12, 1, 9, 0, 0, DateTimeKind.Local).ToUniversalTime(), now));
            Assert.Equal("12/6/2025", Format.Brief(new DateTime(2025, 12, 6, 9, 0, 0, DateTimeKind.Local).ToUniversalTime(), now));
        }
        finally
        {
            CultureInfo.CurrentCulture = culture;
        }
    }

    [Fact]
    public void Never_longer_than_the_full_form()
    {
        foreach (int hours in new[] { 0, 2, 7, 30, 24 * 20, 24 * 400 })
        {
            DateTime at = Now.AddHours(-hours);
            Assert.True(Format.Brief(at, Now).Length <= Format.When(at, Now).Length, $"{hours} hours ago");
        }
    }
}
