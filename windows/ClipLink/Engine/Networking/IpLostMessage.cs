using System.Text.Json;

namespace ClipboardDaemon.Networking;

// The ip_lost envelope (docs/ble-wire.md, section 10.3), sent on a BLE link
// to a "ble-standby" peer: {"Session":"<tag>"} names the IP link the sender
// closed. Values are compared, not JSON text.
public static class IpLostMessage
{
    public const string Type = "ip_lost";

    private sealed record Json(string Session);

    public static string Serialize(string tag) => JsonSerializer.Serialize(new Json(tag), Wire.Json);

    // The tag in a payload, or null when it doesn't parse or isn't a tag.
    public static string? Parse(string? payload)
    {
        if (string.IsNullOrEmpty(payload)) return null;
        try
        {
            using var document = JsonDocument.Parse(payload);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("Session", out var session)
                || session.ValueKind != JsonValueKind.String)
            {
                return null;
            }
            string? tag = session.GetString();
            return StandbySignals.IsTag(tag) ? tag : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}
