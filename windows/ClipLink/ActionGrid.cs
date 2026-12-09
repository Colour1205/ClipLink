using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace ClipLink;

// A row of buttons that stays tidy when it doesn't fit: all in one row, each
// as wide as the widest, when they fit; otherwise rows of equal cells across
// the whole width, the buttons spread evenly over as few rows as fit (four
// are two rows of two). Every button is as high as the highest. In the order
// they're declared, so the last (Delete) ends the last row. Collapsed ones
// take no cell.
public sealed class ActionGrid : Panel
{
    private double spacing = 8;

    // Between buttons, across and down.
    public double Spacing
    {
        get => spacing;
        set
        {
            spacing = value;
            InvalidateMeasure();
        }
    }

    private int columns = 1;
    private Size cell;

    private List<UIElement> Shown() => Children.Where(child => child.Visibility == Visibility.Visible).ToList();

    // A button shown or hidden (Open and Show in folder come and go with the
    // item) changes the cells: a Panel isn't measured again for that by itself.
    private readonly HashSet<UIElement> watched = new();

    private void WatchVisibility()
    {
        foreach (var child in Children)
        {
            if (watched.Add(child)) child.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => InvalidateMeasure());
        }
    }

    protected override Size MeasureOverride(Size available)
    {
        WatchVisibility();
        var shown = Shown();
        double widest = 0, highest = 0;
        foreach (var child in shown)
        {
            child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            widest = Math.Max(widest, child.DesiredSize.Width);
            highest = Math.Max(highest, child.DesiredSize.Height);
        }
        if (shown.Count == 0) return new Size(0, 0);

        double oneRow = shown.Count * widest + spacing * (shown.Count - 1);
        double width = double.IsFinite(available.Width) ? available.Width : oneRow;
        int fit = ColumnFit.Count(width, widest, spacing, shown.Count);
        bool inOneRow = fit >= shown.Count;
        columns = inOneRow ? shown.Count : ColumnFit.Balanced(shown.Count, fit);
        double cellWidth = inOneRow ? widest : Math.Max(0, (width - spacing * (columns - 1)) / columns);
        cell = new Size(cellWidth, highest);
        foreach (var child in shown) child.Measure(cell);

        int rows = (shown.Count + columns - 1) / columns;
        return new Size(columns * cellWidth + spacing * (columns - 1), rows * highest + spacing * (rows - 1));
    }

    protected override Size ArrangeOverride(Size final)
    {
        var shown = Shown();
        for (int i = 0; i < shown.Count; i++)
        {
            int row = i / columns, column = i % columns;
            shown[i].Arrange(new Rect(column * (cell.Width + spacing), row * (cell.Height + spacing), cell.Width, cell.Height));
        }
        foreach (var child in Children)
        {
            if (child.Visibility != Visibility.Visible) child.Arrange(new Rect(0, 0, 0, 0));
        }
        return final;
    }
}
