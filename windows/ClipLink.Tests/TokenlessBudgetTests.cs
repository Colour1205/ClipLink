using ClipboardDaemon.Ble;
using Xunit;

namespace ClipLink.Tests;

// How often a tokenless advert is dialled, whatever its address
// (TokenlessBudget): one at a time, one per 10 s, none near a token match.
public class TokenlessBudgetTests
{
    private static readonly DateTime T0 = new(2026, 12, 12, 9, 0, 0, DateTimeKind.Utc);
    private static DateTime At(double seconds) => T0.AddSeconds(seconds);

    [Fact]
    public void One_dial_at_a_time()
    {
        var budget = new TokenlessBudget();
        Assert.True(budget.TryStart(At(0)));
        Assert.False(budget.TryStart(At(30)));
        budget.Done();
        Assert.True(budget.TryStart(At(30)));
    }

    [Fact]
    public void One_start_per_10_s_even_when_each_ends_at_once()
    {
        var budget = new TokenlessBudget();
        Assert.True(budget.TryStart(At(0)));
        budget.Done();
        Assert.False(budget.TryStart(At(9.9)));
        Assert.True(budget.TryStart(At(10)));
    }

    [Fact]
    public void None_while_a_candidates_token_was_seen_in_the_last_10_s()
    {
        var budget = new TokenlessBudget();
        budget.TokenMatched(At(0));
        Assert.False(budget.TryStart(At(5)));
        Assert.True(budget.TryStart(At(10)));
    }
}
