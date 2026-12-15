// The device chips' and sidebar device rows' model, and the checks that keep
// them from redrawing when nothing really changed. Plain code with no ArkUI
// in it, so entry/src/test can run it.

// What a device chip or sidebar row stands for: All, this device, or another one.
export enum DeviceKind {
  ALL = 'all',
  OWN = 'own',
  PEER = 'peer'
}

// One device to narrow Synced to, as the chips and the sidebar draw it.
export interface DeviceChoice {
  id: string;
  label: string;
  kind: DeviceKind;
}

// The key a chip or row is drawn under: its device, and its label, so a name
// that arrives later draws the chip again with it.
export function choiceKey(choice: DeviceChoice): string {
  return `${choice.id}|${choice.label}`;
}

// Whether two choice lists draw the same: the same devices, labels and kinds
// in the same order.
export function sameChoices(a: DeviceChoice[], b: DeviceChoice[]): boolean {
  return a.length === b.length && a.every((c: DeviceChoice, i: number) =>
    c.id === b[i].id && c.label === b[i].label && c.kind === b[i].kind);
}

// Whether two id lists hold the same ids, in any order.
export function sameIdSet(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((id: string) => b.includes(id));
}
