using ClipboardDaemon.Engine;

namespace ClipLink;

// The Discoverability options as Settings and the pairing view show them, in
// the order they are listed.
internal static class DiscoverabilityChoices
{
    public static readonly Discoverability[] All = { Discoverability.On, Discoverability.WhenPairing, Discoverability.Off };

    public static string Label(Discoverability mode) => mode switch
    {
        Discoverability.Off => "Off",
        Discoverability.WhenPairing => "When pairing",
        _ => "On",
    };

    // Segoe Fluent "View" (the eye), or "Hide" (the eye struck out) for Off.
    public static string Glyph(Discoverability mode) => mode == Discoverability.Off ? "" : "";
}
