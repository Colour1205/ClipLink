// The ClipLink GATT service (docs/ble-wire.md §1).

export const SERVICE_UUID: string = '81060000-e6c4-4609-9a54-2464ab7bfe69';
// Central to peripheral, written with or without response.
export const RX_UUID: string = '81060002-e6c4-4609-9a54-2464ab7bfe69';
// Peripheral to central, notify only.
export const TX_UUID: string = '81060003-e6c4-4609-9a54-2464ab7bfe69';
export const CCCD_UUID: string = '00002902-0000-1000-8000-00805f9b34fb';

// A 128-bit UUID as it goes in an advert: its 16 bytes reversed.
export function uuidLittleEndian(uuid: string): Uint8Array {
  const hex: string = uuid.split('-').join('');
  const out: Uint8Array = new Uint8Array(16);
  for (let i = 0; i < 16; i++) out[15 - i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  return out;
}

// Whether two UUID strings name the same UUID, whatever their case.
export function sameUuid(a: string, b: string): boolean {
  return a.toLowerCase() === b.toLowerCase();
}
