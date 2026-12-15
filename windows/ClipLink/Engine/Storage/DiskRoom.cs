namespace ClipboardDaemon.Storage;

// Whether an incoming file may be written: with no fixed size cap on files,
// the disk is the limit, and a file that would leave less than MinFreeBytes
// free is refused (the stream fails as any failed stream does). Pure, so it
// can be tested on its own; FileStore.FreeBytes says how much is free.
public static class DiskRoom
{
    public const long MinFreeBytes = 256L * 1024 * 1024;

    // size: the file's declared size (0 when unknown). free: the bytes free
    // where it goes, or null when that can't be told (then it is let in).
    public static bool Fits(long size, long? free) =>
        free is not { } bytes || bytes - Math.Max(size, 0) >= MinFreeBytes;
}
