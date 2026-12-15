using ClipboardDaemon.Engine;

namespace ClipLink;

// Debug builds only: ClipLink.exe --label <name> --demo-receive makes the
// first file that hasn't arrived look as if it were arriving, so a test copy
// with no other device can show a transfer's progress (screenshots, checks).
public sealed partial class EngineHost
{
#if DEBUG
    private (string Hash, long Total, long Since)? demoTransfer;

    // A file that is arriving takes about this long, from where it starts.
    private const double DemoSeconds = 240, DemoStart = 0.42;

    internal void StartDemoTransfer()
    {
        var card = cards.Values.FirstOrDefault(card => card.IsReceiving && card.Item.FileHash != null);
        if (card == null)
        {
            Console.WriteLine("[demo] no file waiting for its bytes - nothing to show arriving");
            return;
        }
        // Big enough for a bar (HistoryCard.BarMinBytes).
        long total = Math.Max(card.Item.SizeBytes ?? 0, HistoryCard.BarMinBytes * 3);
        demoTransfer = (card.Item.FileHash!, total, Environment.TickCount64);
        Console.WriteLine($"[demo] showing {card.FileName} as arriving");
        ApplyTransfers();
    }

    private IReadOnlyList<IncomingTransfer> WithDemoTransfer(IReadOnlyList<IncomingTransfer> transfers, long now)
    {
        if (demoTransfer is not var (hash, total, since)) return transfers;
        double done = Math.Min(0.99, DemoStart + (now - since) / 1000.0 / DemoSeconds);
        return transfers.Where(transfer => !string.Equals(transfer.FileHash, hash, StringComparison.OrdinalIgnoreCase))
            .Append(new IncomingTransfer(hash, TransferPhase.Receiving, (long)(total * done), total))
            .ToList();
    }
#else
    private static IReadOnlyList<IncomingTransfer> WithDemoTransfer(IReadOnlyList<IncomingTransfer> transfers, long now) => transfers;
#endif
}
