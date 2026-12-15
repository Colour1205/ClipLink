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
}
