namespace ClipboardDaemon.Ble;

// A trusted peer's BLE key, as Ident tries it.
public sealed record PeerKey(string PeerId, byte[] Key);

// The central's side of Ident (docs/ble-wire.md, section 5) on a fresh
// BleStream: C1, then P1 checked against every key it may be signed with, C2
// with this device's key in use, then P2. Each answer has StepTimeout.
// Returns the peer whose key signed P1, or null when Ident failed (a wrong
// message, no key matched, or a step timed out); the caller closes the
// stream with reason Ident then. p1Matched is told when P1 was signed by
// one of keys: a failure after that is the peer's, while one before it may be
// a stranger replaying a token.
public static class CentralIdent
{
    public static async Task<string?> RunAsync(Stream stream, byte[] ownKey, IReadOnlyList<PeerKey> keys, CancellationToken cancellationToken, Action<string>? p1Matched = null)
    {
        try
        {
            byte[] nc = BleIdent.NewNonce();
            await stream.WriteAsync(BleIdent.C1(nc), cancellationToken);
            byte[] p1 = await ReadStep(stream, BleIdent.P1Length, cancellationToken);
            int match = BleIdent.MatchP1(p1, nc, keys.Select(key => key.Key).ToList());
            if (match < 0) return null;
            p1Matched?.Invoke(keys[match].PeerId);
            byte[] np = BleIdent.ReadP1Nonce(p1)!;
            await stream.WriteAsync(BleIdent.C2(ownKey, nc, np), cancellationToken);
            byte[] p2 = await ReadStep(stream, BleIdent.P2Length, cancellationToken);
            return BleIdent.IsP2(p2) ? keys[match].PeerId : null;
        }
        catch (Exception ex) when (ex is OperationCanceledException or IOException && !cancellationToken.IsCancellationRequested)
        {
            return null;
        }
    }

    private static async Task<byte[]> ReadStep(Stream stream, int length, CancellationToken cancellationToken)
    {
        using var step = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        step.CancelAfter(BleIdent.StepTimeout);
        byte[] message = new byte[length];
        await stream.ReadExactlyAsync(message, step.Token);
        return message;
    }
}
