namespace ClipboardDaemon.Ble;

// Why a BLE stream was closed: the reason byte of a CLOSE packet.
public enum CloseReason : byte
{
    Normal = 0,     // shutting down, or replaced by an IP link
    Gap = 1,        // a gap ran over 2 s
    Window = 2,     // a sequence outside the reorder window
    Overflow = 3,   // unread data over 4 MiB
    Ident = 4,      // Ident failed or timed out
    BadPacket = 5,
}

public enum SegmentKind { Data, Close, Ignore, Invalid }

// One decoded packet. Seq and Payload are for Data, Reason for Close (the raw
// byte: an unknown one means the same as Normal).
public readonly record struct Segment(SegmentKind Kind, int Seq = 0, ReadOnlyMemory<byte> Payload = default, byte Reason = 0);

// The segment layer's packets (docs/ble-wire.md, section 6): header(1) then
// payload. Header bits 7..6 are the type (00 DATA, 10 CLOSE, 01 and 11
// reserved), bits 5..0 the DATA sequence number, mod 64.
public static class SegmentCodec
{
    public const int SeqModulus = 64;
    public const int MaxValue = 512;
    private const int TypeData = 0, TypeClose = 2;

    // The most stream bytes one packet carries when the platform takes values
    // of up to v bytes.
    public static int PayloadMax(int v) => Math.Min(v, MaxValue) - 1;

    public static byte[] Data(int seq, ReadOnlySpan<byte> payload)
    {
        if (payload.IsEmpty) throw new ArgumentException("a DATA packet is never empty", nameof(payload));
        return [Header(TypeData, seq), .. payload];
    }

    public static byte[] Close(CloseReason reason) => [Header(TypeClose, 0), (byte)reason];

    // data cut into packets of PayloadMax(v) bytes, numbered from seq on;
    // seq ends as the number the next packet takes.
    public static List<byte[]> Split(ReadOnlySpan<byte> data, int v, ref int seq)
    {
        int size = PayloadMax(v);
        var packets = new List<byte[]>();
        for (int at = 0; at < data.Length; at += size)
        {
            packets.Add(Data(seq, data.Slice(at, Math.Min(size, data.Length - at))));
            seq = (seq + 1) % SeqModulus;
        }
        return packets;
    }

    public static Segment Decode(ReadOnlyMemory<byte> packet)
    {
        if (packet.IsEmpty) return new Segment(SegmentKind.Invalid);
        byte header = packet.Span[0];
        return (header >> 6) switch
        {
            TypeData => new Segment(SegmentKind.Data, header & 0x3F, packet[1..]),
            TypeClose => new Segment(SegmentKind.Close, Reason: packet.Length > 1 ? packet.Span[1] : (byte)CloseReason.Normal),
            _ => new Segment(SegmentKind.Ignore),
        };
    }

    private static byte Header(int type, int seq) => (byte)((type << 6) | (seq & 0x3F));
}
