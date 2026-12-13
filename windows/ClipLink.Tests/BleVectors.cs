using System.Text.Json;

namespace ClipLink.Tests;

// docs/ble-vectors.json, copied next to the tests by the project file: the
// bytes every app's BLE code must match.
internal static class BleVectors
{
    private static readonly Lazy<JsonElement> Root = new(() =>
    {
        using var document = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ble-vectors.json")));
        return document.RootElement.Clone();
    });

    public static JsonElement Get(string section) => Root.Value.GetProperty(section);

    public static byte[] Hex(this JsonElement element, string name) => Convert.FromHexString(element.GetProperty(name).GetString()!);

    public static string Text(this JsonElement element, string name) => element.GetProperty(name).GetString()!;

    public static string ToHex(byte[] bytes) => Convert.ToHexStringLower(bytes);
}
