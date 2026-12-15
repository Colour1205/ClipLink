using Microsoft.UI.Xaml;

namespace ClipLink;

// Small conversions the tray flyout's templates bind to (x:Bind functions).
public static class FlyoutLook
{
    // A clip on one line: its text with every run of spaces and line breaks
    // made one space (the row cuts it short with "…").
    public static string OneLine(string? text) =>
        string.Join(' ', (text ?? "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    // Under a clip: where it came from and when.
    public static string Meta(string source, string when) => $"{source}  ·  {when}";

    // An item still arriving is shown greyed.
    public static double Dim(bool receiving) => receiving ? 0.45 : 1;

    // Over a tile: a file's whole name (the tile cuts it short); a
    // picture's where from and when, as on the Synced page.
    public static string TileTip(bool isFile, string fileName, string origin) => isFile ? fileName : origin;

    public static Visibility Unless(bool value) => value ? Visibility.Collapsed : Visibility.Visible;
}
