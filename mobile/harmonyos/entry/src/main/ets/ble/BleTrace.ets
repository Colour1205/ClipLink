// The BLE fallback's diagnostic log (hilog, tag ClipLinkNet): state changes
// only, never every evaluation, and devices by their short fingerprint.

import { deviceFingerprint } from '../identity/DeviceName';

export type BleLog = (message: string) => void;

export class BleTrace {
  private sink: BleLog;
  // The last line written per site, or what counted as it.
  private last: Map<string, string> = new Map<string, string>();
  private labels: Map<string, string> = new Map<string, string>();

  constructor(sink: BleLog) {
    this.sink = sink;
  }

  line(message: string): void {
    this.sink(message);
  }

  // Writes `message` only when `key` (the message itself by default)
  // differs from the last one at `site`.
  changed(site: string, message: string, key: string = message): void {
    if (this.last.get(site) === key) return;
    this.last.set(site, key);
    this.sink(message);
  }

  // Everything is written again at the next change.
  reset(): void {
    this.last.clear();
  }

  // The device's short label, e.g. 6B5A·293A.
  id(deviceId: string): string {
    let label: string | undefined = this.labels.get(deviceId);
    if (label === undefined) {
      label = deviceFingerprint(deviceId);
      this.labels.set(deviceId, label);
    }
    return label;
  }
}
