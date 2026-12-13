// Reads the ClipLink token out of what a scan saw (docs/ble-wire.md §2): the
// service data under the ClipLink UUID when the platform parsed it, or else
// the raw advert and scan response bytes, AD structure by AD structure.

import { TOKEN_BYTES, tokenOf } from './AdvertToken';
import { SERVICE_UUID, sameUuid, uuidLittleEndian } from './BleUuids';

const SERVICE_DATA_128: number = 0x21;
const UUID_BYTES: number = 16;
const SERVICE_LE: Uint8Array = uuidLittleEndian(SERVICE_UUID);

function startsWithService(bytes: Uint8Array, at: number): boolean {
  for (let i = 0; i < UUID_BYTES; i++) if (bytes[at + i] !== SERVICE_LE[i]) return false;
  return true;
}

// The token in raw AD bytes, or null when there is no ClipLink service data of
// exactly 6 bytes. A malformed structure ends the walk.
export function tokenInRaw(raw: Uint8Array): Uint8Array | null {
  for (let at = 0; at < raw.length;) {
    const length: number = raw[at];
    if (length === 0 || at + 1 + length > raw.length) return null;
    if (raw[at + 1] === SERVICE_DATA_128 && length === 1 + UUID_BYTES + TOKEN_BYTES && startsWithService(raw, at + 2)) {
      return raw.slice(at + 2 + UUID_BYTES, at + 1 + length);
    }
    at += 1 + length;
  }
  return null;
}

// The token in the platform's service data map, keyed by UUID text in
// whatever case the platform chose.
export function tokenInServiceData(serviceData: Map<string, Uint8Array> | undefined): Uint8Array | null {
  if (serviceData === undefined) return null;
  let found: Uint8Array | null = null;
  serviceData.forEach((value: Uint8Array, uuid: string) => {
    if (found === null && sameUuid(uuid, SERVICE_UUID)) found = tokenOf(value);
  });
  return found;
}
