using System.Text.Json;

namespace ClipboardDaemon.Networking;

// The payloads of the BLE key envelopes (docs/ble-wire.md, section 3), sent
// only to a peer whose handshake named "ble":
//   ble_key      {"Key":"<Base64 of 32 bytes>","Gen":n}
//   ble_key_ack  {"Gen":n}
// Gen is 1 to 2^32 - 1. A ble_key that doesn't parse to exactly that is
// dropped, and not acked.
public static class BleKeyMessage
{
    public const string KeyType = "ble_key";
    public const string AckType = "ble_key_ack";
    public const int KeyLength = 32;

    public sealed record Key(byte[] Bytes, uint Gen);

    private sealed record KeyJson(string Key, uint Gen);
    private sealed record AckJson(uint Gen);

    public static string SerializeKey(ReadOnlySpan<byte> key, uint gen)
    {
        if (key.Length != KeyLength) throw new ArgumentException("a BLE key is 32 bytes", nameof(key));
        if (gen == 0) throw new ArgumentOutOfRangeException(nameof(gen));
        return JsonSerializer.Serialize(new KeyJson(Convert.ToBase64String(key), gen), Wire.Json);
    }

    public static string SerializeAck(uint gen) => JsonSerializer.Serialize(new AckJson(gen), Wire.Json);

    // The key in a ble_key payload, or null if it isn't a valid one.
    public static Key? ParseKey(string? payload)
    {
        if (!TryRoot(payload, out var root) || !TryGen(root, out uint gen)
            || !root.TryGetProperty("Key", out var text) || text.ValueKind != JsonValueKind.String)
        {
            return null;
        }
        byte[] bytes = new byte[KeyLength + 1];
        if (!Convert.TryFromBase64String(text.GetString()!, bytes, out int length) || length != KeyLength) return null;
        return new Key(bytes[..KeyLength], gen);
    }

    // The Gen in a ble_key_ack payload, or null.
    public static uint? ParseAck(string? payload) =>
        TryRoot(payload, out var root) && TryGen(root, out uint gen) ? gen : null;

    private static bool TryRoot(string? payload, out JsonElement root)
    {
        root = default;
        if (string.IsNullOrEmpty(payload)) return false;
        try
        {
            using var document = JsonDocument.Parse(payload);
            if (document.RootElement.ValueKind != JsonValueKind.Object) return false;
            root = document.RootElement.Clone();
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    private static bool TryGen(JsonElement root, out uint gen)
    {
        gen = 0;
        return root.TryGetProperty("Gen", out var value) && value.ValueKind == JsonValueKind.Number
            && value.TryGetUInt32(out gen) && gen >= 1;
    }
}
