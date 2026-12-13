using System.Security.Cryptography;

namespace ClipboardDaemon.Ble;

// The Ident messages that open every BLE stream, before the ClipLink handshake
// (docs/ble-wire.md, section 5). Each side proves it holds a BLE key the other
// knows, without a stable id on air:
//   C1 = 01 + Nc                                         central, 17 bytes
//   P1 = 02 + Np + HMAC(K_p, "CLB1-p" + Nc + Np)[0..16]  peripheral, 33 bytes
//   C2 = 03 + HMAC(K_c, "CLB1-c" + Np + Nc)[0..16]       central, 17 bytes
//   P2 = 04                                              peripheral, 1 byte
// MACs are compared in constant time. Ident is a privacy and anti-spam gate;
// the ECDSA handshake after it is still what authenticates.
public static class BleIdent
{
    public const int NonceLength = 16;
    public const int MacLength = 16;
    public const int C1Length = 1 + NonceLength;
    public const int P1Length = 1 + NonceLength + MacLength;
    public const int C2Length = 1 + MacLength;
    public const int P2Length = 1;
    public static readonly TimeSpan StepTimeout = TimeSpan.FromSeconds(5);

    private const byte C1Tag = 0x01, P1Tag = 0x02, C2Tag = 0x03, P2Tag = 0x04;
    private static ReadOnlySpan<byte> PeripheralLabel => "CLB1-p"u8;
    private static ReadOnlySpan<byte> CentralLabel => "CLB1-c"u8;

    public static byte[] NewNonce() => RandomNumberGenerator.GetBytes(NonceLength);

    public static byte[] C1(ReadOnlySpan<byte> nc) => [C1Tag, .. nc];

    public static byte[] P1(ReadOnlySpan<byte> peripheralKey, ReadOnlySpan<byte> nc, ReadOnlySpan<byte> np) =>
        [P1Tag, .. np, .. Mac(peripheralKey, PeripheralLabel, nc, np)];

    public static byte[] C2(ReadOnlySpan<byte> centralKey, ReadOnlySpan<byte> nc, ReadOnlySpan<byte> np) =>
        [C2Tag, .. Mac(centralKey, CentralLabel, np, nc)];

    public static byte[] P2() => [P2Tag];

    // The central's nonce in a C1, or null if it is not one.
    public static byte[]? ReadC1(ReadOnlySpan<byte> c1) =>
        c1.Length == C1Length && c1[0] == C1Tag ? c1[1..].ToArray() : null;

    // The peripheral's nonce in a P1, or null if it is not one.
    public static byte[]? ReadP1Nonce(ReadOnlySpan<byte> p1) =>
        p1.Length == P1Length && p1[0] == P1Tag ? p1[1..(1 + NonceLength)].ToArray() : null;

    public static bool IsP2(ReadOnlySpan<byte> p2) => p2.Length == P2Length && p2[0] == P2Tag;

    // Which of keys signed this P1 (the central checks every key of its
    // trusted peers), or -1 for none or a malformed P1.
    public static int MatchP1(ReadOnlySpan<byte> p1, ReadOnlySpan<byte> nc, IReadOnlyList<byte[]> keys)
    {
        if (ReadP1Nonce(p1) is not { } np) return -1;
        return Match(p1[(1 + NonceLength)..], PeripheralLabel, nc, np, keys);
    }

    // Which of keys signed this C2 (the peripheral's check), or -1.
    public static int MatchC2(ReadOnlySpan<byte> c2, ReadOnlySpan<byte> nc, ReadOnlySpan<byte> np, IReadOnlyList<byte[]> keys)
    {
        if (c2.Length != C2Length || c2[0] != C2Tag) return -1;
        return Match(c2[1..], CentralLabel, np, nc, keys);
    }

    private static int Match(ReadOnlySpan<byte> mac, ReadOnlySpan<byte> label, ReadOnlySpan<byte> first, ReadOnlySpan<byte> second, IReadOnlyList<byte[]> keys)
    {
        for (int i = 0; i < keys.Count; i++)
        {
            if (CryptographicOperations.FixedTimeEquals(Mac(keys[i], label, first, second), mac)) return i;
        }
        return -1;
    }

    private static byte[] Mac(ReadOnlySpan<byte> key, ReadOnlySpan<byte> label, ReadOnlySpan<byte> first, ReadOnlySpan<byte> second)
    {
        byte[] input = [.. label, .. first, .. second];
        return HMACSHA256.HashData(key, input)[..MacLength];
    }
}
