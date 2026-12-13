namespace ClipboardDaemon.Ble;

// The peripheral's side of Ident (docs/ble-wire.md, sections 5 and 7) on a
// fresh BleStream: read C1, wait until the central subscribed (nothing is
// sent before), send P1 signed with this device's key in use, read C2 and
// find which trusted peer's key signed it, then send P2. All of it within
// Deadline of the central's first event. Returns that peer, or null when
// Ident failed (a wrong message, no key matched, or time ran out); the caller
// then closes the stream with reason Ident and ignores the rest of the
// session (Windows can't disconnect a central).
public static class PeripheralIdent
{
    public static readonly TimeSpan Deadline = BleIdent.StepTimeout;

    // nonce: the Np maker (a test pins it). deadline: Deadline, except in tests.
    public static async Task<string?> RunAsync(Stream stream, Task subscribed, byte[] ownKey, IReadOnlyList<PeerKey> keys,
        CancellationToken cancellationToken, Func<byte[]>? nonce = null, TimeSpan? deadline = null)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(deadline ?? Deadline);
        try
        {
            byte[] c1 = new byte[BleIdent.C1Length];
            await stream.ReadExactlyAsync(c1, timeout.Token);
            if (BleIdent.ReadC1(c1) is not { } nc) return null;
            await subscribed.WaitAsync(timeout.Token);
            byte[] np = (nonce ?? BleIdent.NewNonce)();
            await stream.WriteAsync(BleIdent.P1(ownKey, nc, np), timeout.Token);
            byte[] c2 = new byte[BleIdent.C2Length];
            await stream.ReadExactlyAsync(c2, timeout.Token);
            int match = BleIdent.MatchC2(c2, nc, np, keys.Select(key => key.Key).ToList());
            if (match < 0) return null;
            await stream.WriteAsync(BleIdent.P2(), timeout.Token);
            return keys[match].PeerId;
        }
        catch (Exception ex) when (ex is OperationCanceledException or IOException && !cancellationToken.IsCancellationRequested)
        {
            return null;
        }
    }
}
