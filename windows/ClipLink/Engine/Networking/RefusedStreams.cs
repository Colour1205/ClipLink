namespace ClipboardDaemon.Networking;

// The streams IncomingFiles turned away for disk space whose last chunk
// hasn't come yet: each a file's hash and the sender (owner) streaming it.
// The rest of such a stream is let go of without asking for the file again.
// Not thread-safe: IncomingFiles holds its lock around every call.
internal sealed class RefusedStreams
{
    private readonly HashSet<(string Hash, object Owner)> streams = new(new Comparer());

    public void Add(string hash, object owner) => streams.Add((hash, owner));

    public void Clear(string hash, object owner) => streams.Remove((hash, owner));

    // Forgets every stream owner was sending (its link is gone).
    public void ClearAll(object owner) => streams.RemoveWhere(stream => ReferenceEquals(stream.Owner, owner));

    // Whether a chunk of hash from owner belongs to a refused stream; its last
    // chunk ends the record.
    public bool Tail(string hash, object owner, bool isLast) =>
        isLast ? streams.Remove((hash, owner)) : streams.Contains((hash, owner));

    // A hash in any case; an owner as itself.
    private sealed class Comparer : IEqualityComparer<(string Hash, object Owner)>
    {
        public bool Equals((string Hash, object Owner) x, (string Hash, object Owner) y) =>
            string.Equals(x.Hash, y.Hash, StringComparison.OrdinalIgnoreCase) && ReferenceEquals(x.Owner, y.Owner);

        public int GetHashCode((string Hash, object Owner) stream) =>
            HashCode.Combine(StringComparer.OrdinalIgnoreCase.GetHashCode(stream.Hash), System.Runtime.CompilerServices.RuntimeHelpers.GetHashCode(stream.Owner));
    }
}
