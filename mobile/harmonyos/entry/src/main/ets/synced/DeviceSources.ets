// Which devices the Synced page can be narrowed to (the phone's device chips
// and the wide window's sidebar rows), and the list narrowed to one of them.
// Plain code with no ArkUI in it, so entry/src/test can run it.
//
// The order never depends on anything that changes on its own (connection
// state, the last beacon, arrival order): a device coming online or going
// away never makes the chips or the sidebar rows jump.

// The filter id that means "every device".
export const ALL_DEVICES: string = '';

// What the filter needs to know of a list item: the device that made it (the
// entry's signer key, the same key TrustedDevice.publicKey holds).
export interface DeviceTagged {
  deviceId: string;
}

// A device this one knows of, for the order of the list: whether it is paired
// here, and the name it proved it has (the trust store's, never a beacon's,
// which may change or claim anything).
export interface KnownDevice {
  id: string;
  name: string | null;
  trusted: boolean;
}

function compareKnown(a: KnownDevice, b: KnownDevice): number {
  if (a.trusted !== b.trusted) return a.trusted ? -1 : 1;
  if (a.name !== null && b.name === null) return -1;
  if (a.name === null && b.name !== null) return 1;
  if (a.name !== null && b.name !== null) {
    const an: string = a.name.toLowerCase();
    const bn: string = b.name.toLowerCase();
    if (an !== bn) return an < bn ? -1 : 1;
  }
  return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0);
}

// The ids to pick from, in order: All, then this device when it made any of
// the items, then every other device that made one or is paired here (paired
// before unpaired, then by name, named before unnamed, then by id). A device
// that is neither paired nor in the list is left out, and so is this device
// when it made nothing.
export function deviceSources<T extends DeviceTagged>(items: T[], ownId: string, known: KnownDevice[]): string[] {
  const withItems: Set<string> = new Set<string>();
  for (const item of items) withItems.add(item.deviceId);
  const peers: Map<string, KnownDevice> = new Map<string, KnownDevice>();
  for (const device of known) {
    if (device.id === ownId || device.id === ALL_DEVICES) continue;
    if (!device.trusted && !withItems.has(device.id)) continue;
    const seen: KnownDevice | undefined = peers.get(device.id);
    // A paired record wins over an unpaired one for the same key.
    if (seen === undefined || (!seen.trusted && device.trusted)) peers.set(device.id, device);
  }
  Array.from(withItems).forEach((id: string) => {
    if (id === ownId || id === ALL_DEVICES || peers.has(id)) return;
    peers.set(id, { id: id, name: null, trusted: false });
  });
  const sources: string[] = [ALL_DEVICES];
  if (ownId !== ALL_DEVICES && withItems.has(ownId)) sources.push(ownId);
  Array.from(peers.values()).sort(compareKnown).forEach((d: KnownDevice) => { sources.push(d.id); });
  return sources;
}

// Whether there is anything to choose: two devices or more besides All. With
// one device, All and that device would show the same list.
export function offersChoice(sources: string[]): boolean {
  return sources.filter((id: string) => id !== ALL_DEVICES).length >= 2;
}

// The filter in effect: the one picked while its device is still a source,
// else All (the device was unpaired, or its last item went).
export function resolveDeviceFilter(filterId: string, sources: string[]): string {
  return filterId !== ALL_DEVICES && sources.includes(filterId) ? filterId : ALL_DEVICES;
}

// The items one device made, in their order. All gives the list itself, the
// same array, so nothing built from it is worked out again.
export function filterByDevice<T extends DeviceTagged>(items: T[], filterId: string): T[] {
  if (filterId === ALL_DEVICES) return items;
  return items.filter((item: T) => item.deviceId === filterId);
}

// filterByDevice's answer kept for the list and filter it was last asked
// about: the same array for as long as neither changes. The page's rows are
// cached by that array's identity (see Index.syncedRows), so a new array on
// every draw would build every row again and change nothing on screen but
// flicker.
export class DeviceFilterMemo<T extends DeviceTagged> {
  private source: T[] | null = null;
  private filterId: string = ALL_DEVICES;
  private result: T[] = [];

  filter(items: T[], filterId: string): T[] {
    if (items !== this.source || filterId !== this.filterId) {
      this.source = items;
      this.filterId = filterId;
      this.result = filterByDevice<T>(items, filterId);
    }
    return this.result;
  }
}

// deviceSources' answer kept for the list, this device and the known devices
// it was last asked about (each by identity): it is read by every chip and
// sidebar row as they are drawn.
export class DeviceSourcesMemo<T extends DeviceTagged, K> {
  private items: T[] | null = null;
  private ownId: string = ALL_DEVICES;
  private knownSource: K[] | null = null;
  private result: string[] = [ALL_DEVICES];

  // `knownSource` is the page's own list (its identity is what is compared);
  // `toKnown` turns it into KnownDevices when it has changed.
  sources(items: T[], ownId: string, knownSource: K[], toKnown: (source: K[]) => KnownDevice[]): string[] {
    if (items !== this.items || ownId !== this.ownId || knownSource !== this.knownSource) {
      this.items = items;
      this.ownId = ownId;
      this.knownSource = knownSource;
      this.result = deviceSources<T>(items, ownId, toKnown(knownSource));
    }
    return this.result;
  }
}
