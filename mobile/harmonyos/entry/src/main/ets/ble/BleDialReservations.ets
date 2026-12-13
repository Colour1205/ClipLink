// Which peers a BLE dial is under way to. Kept apart from the IP dials'
// reservations, so a BLE dial never holds up an IP dial to the same peer, nor
// the other way round (docs/ble-v2-plan.md §6).

export class BleDialReservations {
  private held: Set<string> = new Set<string>();

  // False when a BLE dial to it is already under way.
  reserve(deviceId: string): boolean {
    if (this.held.has(deviceId)) return false;
    this.held.add(deviceId);
    return true;
  }

  release(deviceId: string): void {
    this.held.delete(deviceId);
  }
}
