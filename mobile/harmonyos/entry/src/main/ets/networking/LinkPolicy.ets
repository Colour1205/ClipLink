// What may go on a link (docs/ble-fallback-design.md §5). An IP link carries
// everything. A BLE link carries text always, an image only when its raw size
// is within the link's cap (LinkRate), and never a file: file entries,
// file_chunk and file_request wait for IP and the v2 history sync. Checked
// where the peer caps are checked (SyncManager, HistorySync's head) and when
// answering history_request, because a peer may ask for keys it learned
// elsewhere. The receiver never enforces it.

import { ClipboardEntry } from '../crypto/Signing';
import { LinkRate } from './LinkRate';
import { MAX_HEAD_DELETED, MAX_HEAD_KEYS_V2, newestFirst } from './SyncProtocol';
import { utf8Length } from '../storage/FileNames';

// A history_request answer on BLE holds text up to this much content (the
// newest text always, whatever its size, as a live one would go).
export const ANSWER_TEXT_BYTES: number = 4 * 1024;

// A history_head on BLE lists at most the newest BLE_HEAD_KEYS keys and
// BLE_HEAD_DELETED tombstones (docs/ble-wire.md §8): a few KB, where a full
// head of 500 tombstones is about 85 KB. Receivers read both lists as "at
// most"; the next IP link's head carries the rest.
export const BLE_HEAD_KEYS: number = 20;
export const BLE_HEAD_DELETED: number = 50;

export type LinkTransport = 'tcp' | 'ble';

export interface LinkPolicy {
  readonly transport: LinkTransport;
  readonly carriesFiles: boolean;
  // The most keys and tombstones a v2 history_head on this link lists.
  readonly headKeys: number;
  readonly headDeleted: number;
  allows(entry: ClipboardEntry): boolean;
  // The entries of `history` a head on this link lists, in their order.
  headEntries(history: ClipboardEntry[]): ClipboardEntry[];
  // What one history_request answer holds, from the requested entries this
  // link allows, newest first.
  answerEntries(answer: ClipboardEntry[]): ClipboardEntry[];
}

class IpLinkPolicy implements LinkPolicy {
  readonly transport: LinkTransport = 'tcp';
  readonly carriesFiles: boolean = true;
  readonly headKeys: number = MAX_HEAD_KEYS_V2;
  readonly headDeleted: number = MAX_HEAD_DELETED;

  allows(entry: ClipboardEntry): boolean {
    return true;
  }

  headEntries(history: ClipboardEntry[]): ClipboardEntry[] {
    return history;
  }

  answerEntries(answer: ClipboardEntry[]): ClipboardEntry[] {
    return answer;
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
  readonly headKeys: number = BLE_HEAD_KEYS;
  readonly headDeleted: number = BLE_HEAD_DELETED;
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

  // Text up to ANSWER_TEXT_BYTES and only the newest picture, so one answer
  // can't hold the link for minutes. The rest is left out, as keys this
  // device lacks are; the asker gets it from the head of its next IP link.
  answerEntries(answer: ClipboardEntry[]): ClipboardEntry[] {
    const out: ClipboardEntry[] = [];
    let imageTaken: boolean = false;
    let textBytes: number = 0;
    for (const entry of newestFirst(answer.filter((e: ClipboardEntry) => this.allows(e)))) {
      if (entry.Type === 'image') {
        if (imageTaken) continue;
        imageTaken = true;
        out.push(entry);
        continue;
      }
      const size: number = utf8Length(entry.Content);
      if (textBytes > 0 && textBytes + size > ANSWER_TEXT_BYTES) continue;
      textBytes += Math.max(size, 1);
      out.push(entry);
    }
    return out;
  }

  private imageFits(entry: ClipboardEntry): boolean {
    return base64RawBytes(entry.Content) <= this.rate.capBytes;
  }
}
