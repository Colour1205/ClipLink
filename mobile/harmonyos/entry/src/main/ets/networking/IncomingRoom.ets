// What keeps an incoming file in bounds now that there is no fixed size cap
// (docs/protocol.md "Limits"): a stream never brings more bytes than the size
// its signed entry declares, and one is only taken while the disk keeps
// MIN_FREE_BYTES free after it. Plain code, so entry/src/test can run it;
// SyncManager asks it at a stream's chunk 0 and before each write (StreamBound).

// A file is refused when taking it would leave less than this free.
export const MIN_FREE_BYTES: number = 256 * 1024 * 1024;

// Whether a file of `declared` bytes (below 0: not known) fits on a disk with
// `free` bytes free (below 0: not known) and still leaves MIN_FREE_BYTES. A
// free size that can't be read never refuses a file: the write then fails as
// it always could, and the transfer is given up as a failed one is.
export function roomFor(declared: number, free: number): boolean {
  if (free < 0) return true;
  return free - Math.max(declared, 0) >= MIN_FREE_BYTES;
}

// Whether `received` bytes, plus a chunk of `incoming` more, go past the
// `declared` size (below 0: not known, nothing to hold it to).
export function pastDeclared(received: number, incoming: number, declared: number): boolean {
  return declared >= 0 && received + incoming > declared;
}

// What one taken stream may write next, asked before each of its writes.
// The entry that declares a new file's size is still being checked when its
// sender's chunk 0 arrives (the sender streams it straight after the entry),
// so the room check at chunk 0 usually can't count the file yet. Once the
// declared size is known, the room for what is still to come is checked once;
// until then each write must leave MIN_FREE_BYTES free, so a stream whose
// entry never comes (refused, or never sent) is bounded by the disk floor.
export type StreamVerdict = 'write' | 'past-declared' | 'no-room';

export class StreamBound {
  private sizeChecked: boolean = false;

  // `free` is read only when needed (below 0: not known, never refuses).
  next(received: number, incoming: number, declared: number, free: () => number): StreamVerdict {
    if (declared < 0) return roomFor(incoming, free()) ? 'write' : 'no-room';
    if (pastDeclared(received, incoming, declared)) return 'past-declared';
    if (this.sizeChecked) return 'write';
    this.sizeChecked = true;
    return roomFor(declared - received, free()) ? 'write' : 'no-room';
  }
}

// The size each file's signed entry declares, by lowercase hash, for the files
// this device has asked for. Two entries naming one hash with different sizes
// can't both be right (the hash fixes the bytes): the larger is kept, so a
// genuine copy is never cut short, and the hash check still catches the rest.
export class DeclaredSizes {
  private sizes: Map<string, number> = new Map<string, number>();

  note(fileHash: string, size: number): void {
    if (typeof size !== 'number' || !isFinite(size) || size < 0) return;
    const key: string = fileHash.toLowerCase();
    this.sizes.set(key, Math.max(this.sizes.get(key) ?? 0, Math.floor(size)));
  }

  // The declared size, or -1 when no entry asked for gave one.
  of(fileHash: string): number {
    return this.sizes.get(fileHash.toLowerCase()) ?? -1;
  }
}

// The files refused for want of room on this run: not asked for again by the
// automatic retries (each would only be refused again), but asked for again
// when a device connects or a new entry wants them, when there may be room.
export class NoRoom {
  private hashes: Set<string> = new Set<string>();

  refuse(fileHash: string): void {
    this.hashes.add(fileHash.toLowerCase());
  }

  has(fileHash: string): boolean {
    return this.hashes.has(fileHash.toLowerCase());
  }

  // Asked for again on purpose: the check is made afresh at its next chunk 0.
  forget(fileHash: string): void {
    this.hashes.delete(fileHash.toLowerCase());
  }
}
