// One GATT connection as the segment layer sees it: packets out, packets in.
// The central's side writes Rx and hears Tx notifications; the peripheral's
// side notifies Tx to that one central and hears its Rx writes
// (docs/ble-wire.md §6, §7). Both radios implement this, and the tests join
// two of them back to back.
export interface PacketPipe {
  // Hands one packet to the radio. Resolves once the platform took it; at
  // most one is outstanding at a time (BleStream waits for each).
  send(packet: Uint8Array): Promise<void>;
  // V for the next packet: the largest value the link takes right now.
  valueBytes(): number;
  onPacket(callback: (packet: Uint8Array) => void): void;
  // The connection went away (disconnected, radio off).
  onDrop(callback: () => void): void;
  // Ends the connection from this side.
  drop(): void;
}
