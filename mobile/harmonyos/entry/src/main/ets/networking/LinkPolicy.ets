// What may go on a link (docs/ble-fallback-design.md §5). An IP link carries
// everything. A BLE link carries text only: images, file entries, file_chunk
// and file_request wait for IP and the v2 history sync. Checked
// where the peer caps are checked (SyncManager, HistorySync's head) and when
// answering history_request, because a peer may ask for keys it learned
// elsewhere. The receiver never enforces it.

import { ClipboardEntry } from '../crypto/Signing';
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

class BleLinkPolicy implements LinkPolicy {
  readonly transport: LinkTransport = 'ble';
  readonly carriesFiles: boolean = false;
  readonly headKeys: number = BLE_HEAD_KEYS;
  readonly headDeleted: number = BLE_HEAD_DELETED;

  allows(entry: ClipboardEntry): boolean {
    return entry.Type === 'text';
  }

  headEntries(history: ClipboardEntry[]): ClipboardEntry[] {
    return history.filter((entry: ClipboardEntry) => this.allows(entry));
  }

  // Text up to ANSWER_TEXT_BYTES, so one answer can't hold the link for
  // minutes. The rest is left out, as keys this device lacks are; the asker
  // gets it from the head of its next IP link.
  answerEntries(answer: ClipboardEntry[]): ClipboardEntry[] {
    const out: ClipboardEntry[] = [];
    let textBytes: number = 0;
    for (const entry of newestFirst(this.headEntries(answer))) {
      const size: number = utf8Length(entry.Content);
      if (textBytes > 0 && textBytes + size > ANSWER_TEXT_BYTES) continue;
      textBytes += Math.max(size, 1);
      out.push(entry);
    }
    return out;
  }
}

export const BLE_LINK_POLICY: LinkPolicy = new BleLinkPolicy();
