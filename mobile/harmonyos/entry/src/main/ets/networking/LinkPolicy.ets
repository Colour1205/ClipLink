// What may go on a link (docs/ble-fallback-design.md §5). An IP link carries
// everything. A BLE link carries text always, an image only when its raw size
// is within the link's cap (LinkRate), and never a file: file entries,
// file_chunk and file_request wait for IP and the v2 history sync. Checked
// where the peer caps are checked (SyncManager, HistorySync's head) and when
// answering history_request, because a peer may ask for keys it learned
// elsewhere. The receiver never enforces it.

import { ClipboardEntry } from '../crypto/Signing';
import { LinkRate } from './LinkRate';
import { newestFirst } from './SyncProtocol';

export type LinkTransport = 'tcp' | 'ble';

export interface LinkPolicy {
  readonly transport: LinkTransport;
  readonly carriesFiles: boolean;
  allows(entry: ClipboardEntry): boolean;
  // The entries of `history` a head on this link lists, in their order.
  headEntries(history: ClipboardEntry[]): ClipboardEntry[];
}

class IpLinkPolicy implements LinkPolicy {
  readonly transport: LinkTransport = 'tcp';
  readonly carriesFiles: boolean = true;

  allows(entry: ClipboardEntry): boolean {
    return true;
  }

  headEntries(history: ClipboardEntry[]): ClipboardEntry[] {
    return history;
  }
}

export const IP_LINK_POLICY: LinkPolicy = new IpLinkPolicy();

// The bytes a Base64 text decodes to, without decoding it.
export function base64RawBytes(base64: string): number {
  let length: number = base64.length;
  while (length > 0 && base64.charAt(length - 1) === '=') length--;
  return Math.floor(length * 3 / 4);
}

export class BleLinkPolicy implements LinkPolicy {
  readonly transport: LinkTransport = 'ble';
  readonly carriesFiles: boolean = false;
  private rate: LinkRate;

  constructor(rate: LinkRate) {
    this.rate = rate;
  }

  allows(entry: ClipboardEntry): boolean {
    if (entry.Type === 'text') return true;
    if (entry.Type === 'image') return this.imageFits(entry);
    return false;
  }

  // Text keys, plus at most the newest image that fits.
  headEntries(history: ClipboardEntry[]): ClipboardEntry[] {
    const image: ClipboardEntry | undefined = newestFirst(history)
      .find((entry: ClipboardEntry) => entry.Type === 'image' && this.imageFits(entry));
    return history.filter((entry: ClipboardEntry) => entry.Type === 'text' || entry === image);
  }

  private imageFits(entry: ClipboardEntry): boolean {
    return base64RawBytes(entry.Content) <= this.rate.capBytes;
  }
}
