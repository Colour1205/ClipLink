using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace ClipLink;

// The divider between a list and its pane on a wide window: dragged (mouse,
// pen or touch) or moved with the arrow keys once focused, it makes the pane
// wider or narrower; a double click gives the pane back its own width. It
// only reports the movement - the page owns the width and remembers it.
public sealed partial class PaneSplitter : ContentControl
{
    // Epx the pane should grow by (negative: shrink).
    public event EventHandler<double>? Resized;
    // A drag or a key press is over: the width can be saved.
    public event EventHandler? ResizeFinished;
    public event EventHandler? ResetRequested;

    private const double KeyStep = 16;
    // Shown only under the pointer, while dragging or focused: at rest the
    // pane's own border is the divider.
    private readonly Border line = new()
    {
        Width = 3,
        CornerRadius = new CornerRadius(1.5),
        HorizontalAlignment = HorizontalAlignment.Center,
        Opacity = 0,
    };
    private double? dragX;
    private bool hovered;

    public PaneSplitter()
    {
        Width = 8;
        HorizontalAlignment = HorizontalAlignment.Left;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        IsTabStop = true;
        UseSystemFocusVisuals = true;
        AutomationProperties.SetName(this, "Pane width");
        line.Background = (Brush)Application.Current.Resources["ControlStrongStrokeColorDefaultBrush"];
        // (A background: the whole strip takes the pointer, not just the line.)
        Content = new Grid { Background = new SolidColorBrush(Colors.Transparent), Children = { line } };
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast);

        PointerEntered += (_, _) => { hovered = true; UpdateLine(); };
        PointerExited += (_, _) => { hovered = false; UpdateLine(); };
        PointerPressed += OnPressed;
        PointerMoved += OnMoved;
        PointerReleased += (_, e) => { ReleasePointerCapture(e.Pointer); EndDrag(); };
        PointerCaptureLost += (_, _) => EndDrag();
        DoubleTapped += (_, e) =>
        {
            e.Handled = true;
            ResetRequested?.Invoke(this, EventArgs.Empty);
        };
        KeyDown += OnKeyDown;
        GotFocus += (_, _) => UpdateLine();
        LostFocus += (_, _) => UpdateLine();
    }

    private void UpdateLine() => line.Opacity = hovered || dragX != null || FocusState == FocusState.Keyboard ? 1 : 0;

    private void OnPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        // Window coordinates: they stay put while the column under the
        // divider moves with the drag.
        dragX = e.GetCurrentPoint(null).Position.X;
        CapturePointer(e.Pointer);
        UpdateLine();
        e.Handled = true;
    }

    private void OnMoved(object sender, PointerRoutedEventArgs e)
    {
        if (dragX is not double from) return;
        double x = e.GetCurrentPoint(null).Position.X;
        dragX = x;
        // The pane is on the right: dragging left makes it wider.
        if (x != from) Resized?.Invoke(this, from - x);
        e.Handled = true;
    }

    private void EndDrag()
    {
        if (dragX == null) return;
        dragX = null;
        UpdateLine();
        ResizeFinished?.Invoke(this, EventArgs.Empty);
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        double grow = e.Key switch
        {
            VirtualKey.Left => KeyStep,
            VirtualKey.Right => -KeyStep,
            _ => 0,
        };
        if (grow == 0) return;
        e.Handled = true;
        Resized?.Invoke(this, grow);
        ResizeFinished?.Invoke(this, EventArgs.Empty);
    }
}
