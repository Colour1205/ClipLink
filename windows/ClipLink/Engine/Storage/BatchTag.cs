using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace ClipboardDaemon.Storage;

// The optional, unsigned "Batch" field of an entry: one user action sent
// Count entries at once (several files picked on a phone, a multi-file copy
// here), and this one is number Index of them. The receiver puts the whole
// set on its clipboard in one write (see ReceivedBatches); written one by
// one, each write emptied the clipboard and only one item was left on it.
// Like Name it is a hint, not content: it is not signed, not part of Key()
// or of dedupe, and an invalid one is read as no batch (BatchTagJsonConverter).
public sealed record BatchTag(string Id, int Index, int Count)
{
    public const int MinCount = 2;
    public const int MaxCount = 100; // at least the history cap (HistoryAccess.MaxHistoryItems)
    public const int MaxIdChars = 64;

    public bool IsValid =>
        !string.IsNullOrEmpty(Id) && Id.Length <= MaxIdChars
        && Count is >= MinCount and <= MaxCount
        && Index >= 0 && Index < Count;

    // One tag per item of an action that sends count entries, in the order
    // they go out. Only the last kept of them are tagged, all with the same
    // fresh Id: a receiver keeps only its newest history items (pass
    // HistoryAccess.MaxHistoryItems), and a member it has trimmed can't go on
    // its clipboard, so a Count above that could never be met. Never more
    // than MaxCount are tagged. Nulls for the rest, and for all of them when
    // fewer than MinCount would be tagged.
    public static IReadOnlyList<BatchTag?> For(int count, int kept = MaxCount)
    {
        var tags = new BatchTag?[Math.Max(count, 0)];
        int tagged = Math.Min(count, Math.Min(kept, MaxCount));
        if (tagged < MinCount) return tags;
        string id = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
        for (int index = 0; index < tagged; index++) tags[count - tagged + index] = new BatchTag(id, index, tagged);
        return tags;
    }
}

// Reads a Batch field only when it is exactly right - an object with a
// non-empty string Id of at most MaxIdChars, and whole numbers Index and
// Count within bounds - and as null otherwise, without failing the entry: a
// malformed hint must not cost the item itself.
public sealed class BatchTagJsonConverter : JsonConverter<BatchTag?>
{
    public override BatchTag? Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.StartObject)
        {
            reader.Skip();
            return null;
        }
        using var document = JsonDocument.ParseValue(ref reader);
        var root = document.RootElement;
        if (!root.TryGetProperty("Id", out var id) || id.ValueKind != JsonValueKind.String
            || !TryGetInt(root, "Index", out int index) || !TryGetInt(root, "Count", out int count))
        {
            return null;
        }
        string? idText;
        try { idText = id.GetString(); }
        catch (InvalidOperationException) { return null; }
        var tag = new BatchTag(idText ?? "", index, count);
        return tag.IsValid ? tag : null;
    }

    private static bool TryGetInt(JsonElement root, string name, out int value)
    {
        value = 0;
        return root.TryGetProperty(name, out var element)
            && element.ValueKind == JsonValueKind.Number
            && element.TryGetInt32(out value);
    }

    public override void Write(Utf8JsonWriter writer, BatchTag? value, JsonSerializerOptions options)
    {
        if (value == null)
        {
            writer.WriteNullValue();
            return;
        }
        writer.WriteStartObject();
        writer.WriteString("Id", value.Id);
        writer.WriteNumber("Index", value.Index);
        writer.WriteNumber("Count", value.Count);
        writer.WriteEndObject();
    }
}
