using System.Security.Cryptography;

namespace ClipboardDaemon.Networking;

// The hot standby's numbers and pure rules (docs/ble-wire.md, section 10),
// the same on every platform: when an IP link looks dead next to a live BLE
// standby, which lines are also sent on the standby, and a session's tag.
public static class StandbySignals
{
    public static readonly TimeSpan Heartbeat = TimeSpan.FromMilliseconds(3000);
    public static readonly TimeSpan IpSilence = TimeSpan.FromMilliseconds(6500);
    public static readonly TimeSpan Tick = TimeSpan.FromMilliseconds(1000);
    public const int DualSendMaxLine = 4096;

    private const int TagBytes = 8;
    private static ReadOnlySpan<byte> TagLabel => "CLB1-tag"u8;

    // The IP link has read nothing for IpSilence while the standby heard
    // something less than IpSilence ago.
    public static bool IpLooksDead(TimeSpan ipSilent, TimeSpan standbySilent) =>
        ipSilent >= IpSilence && standbySilent < IpSilence;

    // Whether a line of this type also goes on the standby. sealedLineBytes:
    // the Base64 line as written, without its line end.
    public static bool DualSendable(string type, int sealedLineBytes) =>
        type == "delete" || (type == "entry" && sealedLineBytes <= DualSendMaxLine);

    // The Base64 line a message of plainBytes seals into (nonce, tag, cipher).
    public static int SealedLineBytes(int plainBytes) => (12 + 16 + plainBytes + 2) / 3 * 4;

    // lowercase hex(SHA-256("CLB1-tag" || sessionKey)[0..8]). Not secret, but
    // never logged next to the key, and the key never is.
    public static string SessionTag(ReadOnlySpan<byte> sessionKey)
    {
        byte[] input = [.. TagLabel, .. sessionKey];
        return Convert.ToHexStringLower(SHA256.HashData(input).AsSpan(0, TagBytes));
    }

    // 16 lowercase hex characters, as a tag is written.
    public static bool IsTag(string? tag) =>
        tag is { Length: TagBytes * 2 } && tag.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
}
