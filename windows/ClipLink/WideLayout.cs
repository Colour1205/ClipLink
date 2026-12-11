namespace ClipLink;

// When a page puts a list and its detail side by side instead of one over the
// other. Plain C# on purpose (no WinUI), so ClipLink.Tests can link it in.
internal static class WideLayout
{
    // The window's width (epx) from which Synced and Devices show a preview
    // or detail pane beside their list.
    public const double MinWidth = 1000;

    public static bool IsWide(double windowWidth) => windowWidth >= MinWidth;

    // How wide the pane beside the list is: about two fifths of the page,
    // never narrower than a phone's screen nor wider than reads well.
    public static double PaneWidth(double pageWidth) => Math.Clamp(Math.Round(pageWidth * 0.4), 360, 560);

    // Dragged wider or narrower (PaneSplitter), the pane still leaves the list
    // room for its cards, and stays wide enough to read.
    public const double MinPaneWidth = 320, MinListWidth = 440;

    // preferred: the width the user dragged it to, or null for its own width.
    public static double PaneWidth(double pageWidth, double? preferred) =>
        preferred is double want
            ? Math.Clamp(Math.Round(want), MinPaneWidth, Math.Max(MinPaneWidth, pageWidth - MinListWidth))
            : PaneWidth(pageWidth);
}
