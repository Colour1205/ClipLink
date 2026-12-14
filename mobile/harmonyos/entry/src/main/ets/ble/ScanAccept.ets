// Which scan results the central reports (docs/ble-wire.md §2). The PC's
// advert carries the ClipLink token as service data but may lack the ClipLink
// UUID in its UUID lists, and HarmonyOS mislabels 128-bit service data, so the
// raw bytes are read first. A connectable result counts when it carries a
// token, or, tokenless, when its UUID list names ClipLink.

import { SERVICE_UUID, sameUuid } from './BleUuids';
import { tokenInRaw, tokenInServiceData } from './AdvertParse';

// What a scan result offers, apart from the platform type.
export interface ScanSeen {
  connectable: boolean;
  raw: Uint8Array;
  serviceData: Map<string, Uint8Array> | undefined;
  serviceUuids: string[] | undefined;
}

export interface ScanVerdict {
  token: Uint8Array | null;
}

function listsClipLink(uuids: string[] | undefined): boolean {
  return (uuids ?? []).some((uuid: string) => sameUuid(uuid, SERVICE_UUID));
}

// The verdict for a result worth reporting, or null to ignore it.
export function acceptScan(seen: ScanSeen): ScanVerdict | null {
  if (!seen.connectable) return null;
  const token: Uint8Array | null = tokenInRaw(seen.raw) ?? tokenInServiceData(seen.serviceData);
  if (token !== null) return { token: token };
  return listsClipLink(seen.serviceUuids) ? { token: null } : null;
}
