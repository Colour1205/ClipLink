namespace ClipLink;

// A device's icon (Segoe Fluent Icons): this PC, or another device.
internal static class DeviceGlyphs
{
    public const string ThisPC = "\uE770";
    public const string Other = "\uE975";

    public static string For(bool thisPC) => thisPC ? ThisPC : Other;
}
