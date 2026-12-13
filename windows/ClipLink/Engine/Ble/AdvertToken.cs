using System.Security.Cryptography;

namespace ClipboardDaemon.Ble;

// The 6-byte token in a ClipLink scan response (docs/ble-wire.md, section 4):
// salt(3) followed by HMAC-SHA256(key, "CLB1-adv" + salt)[0..3]. Only a device
// holding the advertiser's BLE key can tell whose it is. A hint: Ident is the
// check.
public static class AdvertToken
{
    public const int SaltLength = 3;
    public const int Length = 6;
    private static ReadOnlySpan<byte> Label => "CLB1-adv"u8;

    public static byte[] NewSalt() => RandomNumberGenerator.GetBytes(SaltLength);

    public static byte[] Make(ReadOnlySpan<byte> key, ReadOnlySpan<byte> salt)
    {
        if (salt.Length != SaltLength) throw new ArgumentException("salt must be 3 bytes", nameof(salt));
        byte[] token = new byte[Length];
        salt.CopyTo(token);
        Tag(key, salt).CopyTo(token.AsSpan(SaltLength));
        return token;
    }

    // Whether token was made with key. Anything but 6 bytes never matches.
    public static bool Matches(ReadOnlySpan<byte> key, ReadOnlySpan<byte> token)
    {
        if (token.Length != Length) return false;
        return CryptographicOperations.FixedTimeEquals(Tag(key, token[..SaltLength]), token[SaltLength..]);
    }

    private static byte[] Tag(ReadOnlySpan<byte> key, ReadOnlySpan<byte> salt)
    {
        Span<byte> input = stackalloc byte[Label.Length + SaltLength];
        Label.CopyTo(input);
        salt.CopyTo(input[Label.Length..]);
        return HMACSHA256.HashData(key, input)[..(Length - SaltLength)];
    }
}
