namespace ClipLink;

// How many columns fit across a width: the Synced grid's cards
// (MasonryLayout) and the full view's buttons (ActionGrid). Plain C# on
// purpose (no WinUI), so ClipLink.Tests can link it in.
internal static class ColumnFit
{
    // As many columns at least minWidth wide as fit in width with gap between
    // them, from 1 to max.
    public static int Count(double width, double minWidth, double gap, int max = int.MaxValue)
    {
        if (!double.IsFinite(width) || !double.IsFinite(minWidth) || minWidth + gap <= 0) return 1;
        int fit = (int)Math.Floor((width + gap) / (minWidth + gap));
        return Math.Clamp(fit, 1, Math.Max(1, max));
    }

    // count items in rows of equal cells, at most fit to a row: as few rows
    // as that allows, with the items spread evenly over them (4 in rows of 3
    // are 2 and 2, not 3 and 1). How many columns that is.
    public static int Balanced(int count, int fit)
    {
        if (count <= 0) return 1;
        fit = Math.Max(1, fit);
        int rows = (count + fit - 1) / fit;
        return (count + rows - 1) / rows;
    }
}
