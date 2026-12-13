namespace ClipboardDaemon.Networking;

// A link's measured send rate, and the biggest picture that goes over it
// (design section 5): ImageCapBytes = clamp(rate x 40 s / 1.8, 128 KiB, 2 MiB),
// where rate is an average (EWMA) of the lines of 16 KB or more sent so far.
// Until one is measured the cap is 1 MiB, or what seed (the last rate measured
// for that peer in this run) gives. Thread-safe.
public sealed class LinkRate
{
    public const int MinSampleBytes = 16 * 1024;
    public const long DefaultCapBytes = 1L << 20;
    public const long MinCapBytes = 128L * 1024;
    public const long MaxCapBytes = 2L << 20;
    private const double SendSeconds = 40;
    private const double Overhead = 1.8; // Base64, JSON and encryption on a raw picture
    private const double Weight = 0.3;   // of the newest sample

    private readonly object gate = new();
    private double? bytesPerSecond;

    public LinkRate(double? seed = null)
    {
        if (seed is > 0) bytesPerSecond = seed;
    }

    public double? BytesPerSecond
    {
        get { lock (gate) return bytesPerSecond; }
    }

    // One line of bytes written in elapsed. Lines under MinSampleBytes say
    // more about latency than throughput, and are left out.
    public void Record(long bytes, TimeSpan elapsed)
    {
        if (bytes < MinSampleBytes || elapsed <= TimeSpan.Zero) return;
        double sample = bytes / elapsed.TotalSeconds;
        lock (gate)
        {
            bytesPerSecond = bytesPerSecond is { } rate ? rate + Weight * (sample - rate) : sample;
        }
    }

    public long ImageCapBytes => CapFor(BytesPerSecond);

    public static long CapFor(double? bytesPerSecond) => bytesPerSecond is not { } rate
        ? DefaultCapBytes
        : Math.Clamp((long)(rate * SendSeconds / Overhead), MinCapBytes, MaxCapBytes);
}
