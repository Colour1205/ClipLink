using Xunit;

namespace ClipLink.Tests;

// How many columns fit (ColumnFit): the Synced grid's cards and the full
// view's buttons.
public class ColumnFitTests
{
    [Fact]
    public void As_many_columns_as_fit_with_the_gaps_between()
    {
        // 3 x 220 + 2 x 12 = 684: three fit in 684, not in 683.
        Assert.Equal(3, ColumnFit.Count(684, 220, 12));
        Assert.Equal(2, ColumnFit.Count(683, 220, 12));
        Assert.Equal(4, ColumnFit.Count(1000, 220, 12));
    }

    [Fact]
    public void Always_one_and_never_more_than_the_most()
    {
        Assert.Equal(1, ColumnFit.Count(100, 220, 12));
        Assert.Equal(1, ColumnFit.Count(double.PositiveInfinity, 220, 12));
        Assert.Equal(1, ColumnFit.Count(double.NaN, 220, 12));
        Assert.Equal(1, ColumnFit.Count(5000, 220, 12, max: 1));
        Assert.Equal(4, ColumnFit.Count(5000, 150, 8, max: 4));
    }

    [Fact]
    public void Rows_are_balanced()
    {
        Assert.Equal(2, ColumnFit.Balanced(4, 3)); // 2 + 2, not 3 + 1
        Assert.Equal(2, ColumnFit.Balanced(4, 2));
        Assert.Equal(3, ColumnFit.Balanced(5, 3)); // 3 + 2
        Assert.Equal(1, ColumnFit.Balanced(3, 1));
        Assert.Equal(3, ColumnFit.Balanced(3, 5));
    }
}
