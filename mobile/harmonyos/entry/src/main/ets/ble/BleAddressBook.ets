// Which trusted device a BLE address turned out to be (docs/ble-v2-plan.md
// §2): written only after Ident proves it, so a tokenless advert (a Windows
// PC's) from a known address is dialled at once as that device, and one whose
// device needs no link is left alone. Kept for 24 h, at most 16 addresses,
// on disk through BookStore. A PC that changes its address only misses here.

export const BOOK_TTL_MS: number = 24 * 3600000;
export const BOOK_MAX: number = 16;

export interface BookEntry {
  address: string;
  deviceId: string;
  at: number;
}

// Where the book is kept: the JSON of its entries.
export interface BookStore {
  read: () => string;
  write: (json: string) => void;
}

function parseEntries(json: string): BookEntry[] {
  try {
    const parsed: BookEntry[] = JSON.parse(json) as BookEntry[];
    if (!Array.isArray(parsed)) return [];
    return parsed.filter((e: BookEntry) => e !== null && typeof e === 'object' && typeof e.address === 'string'
      && typeof e.deviceId === 'string' && typeof e.at === 'number');
  } catch (e) {
    return [];
  }
}

export class BleAddressBook {
  private entries: BookEntry[];
  private store: BookStore | null;
  private now: () => number;

  constructor(store: BookStore | null = null, now: () => number = Date.now) {
    this.store = store;
    this.now = now;
    this.entries = store === null ? [] : parseEntries(store.read()).slice(0, BOOK_MAX);
  }

  // Ident proved `deviceId` is at `address`.
  learn(address: string, deviceId: string): void {
    const rest: BookEntry[] = this.fresh().filter((e: BookEntry) => e.address !== address);
    const entry: BookEntry = { address: address, deviceId: deviceId, at: this.now() };
    this.entries = [entry].concat(rest).slice(0, BOOK_MAX);
    this.save();
  }

  // Who was last proved to be at `address`, within the 24 h.
  owner(address: string): string | null {
    const entry: BookEntry | undefined = this.fresh().find((e: BookEntry) => e.address === address);
    return entry === undefined ? null : entry.deviceId;
  }

  // The device was removed or blocked: none of its addresses is kept.
  forget(deviceId: string): void {
    const kept: BookEntry[] = this.entries.filter((e: BookEntry) => e.deviceId !== deviceId);
    if (kept.length === this.entries.length) return;
    this.entries = kept;
    this.save();
  }

  private fresh(): BookEntry[] {
    const at: number = this.now();
    return this.entries.filter((e: BookEntry) => at - e.at < BOOK_TTL_MS);
  }

  private save(): void {
    this.store?.write(JSON.stringify(this.entries));
  }
}
