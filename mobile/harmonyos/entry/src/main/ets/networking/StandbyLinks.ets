// Hot standby beside IP (docs/ble-v2-plan.md §3, docs/ble-wire.md §10): the
// standby slot, the lines that also go on it, the IP silence rule, and
// ip_lost both ways. SyncManager owns the connection map and calls in here;
// this only reads the map through StandbyHost.

import { DrainingLink, LinkDrain } from './LinkDrain';
import { takesStandby } from './PeerCaps';
import { dualSendable, ipLooksDead, ipLostLine, parseIpLostTag } from './StandbySignals';

// What a link needs to be one end of a standby pair (a PeerConnection).
export interface StandbyLink extends DrainingLink {
  readonly peerDeviceId: string;
  readonly peerCaps: string[];
  readonly isBleLink: boolean;
  readonly silentMs: number;
  readonly sessionTag: string;
  send(json: string): Promise<void>;
}

export interface StandbyHost<T extends StandbyLink> {
  // The peer's link in the connection map.
  mapLink: (deviceId: string) => T | undefined;
  log: (message: string) => void;
  // How a peer is named in the log.
  label: (deviceId: string) => string;
}

function sendQuietly(link: StandbyLink, json: string): void {
  link.send(json).catch(() => { /* the read loop reports the link gone */ });
}

export class StandbyLinks<T extends StandbyLink> {
  readonly slot: LinkDrain<T>;
  private host: StandbyHost<T>;
  // IP links closed because the peer's ip_lost named them: none goes back.
  private toldByPeer: Set<T> = new Set<T>();
  // A head that came on a parked link: the peer promoted it before this side
  // did. Read once this side promotes it too.
  private heads: Map<T, string> = new Map<T, string>();

  constructor(host: StandbyHost<T>, now: () => number = Date.now) {
    this.host = host;
    this.slot = new LinkDrain<T>(now, (link: T) => takesStandby(link.peerCaps));
    this.slot.watch((deviceId: string, link: T) => { this.checkSilence(deviceId, link); });
  }

  // The parked BLE link of a cap peer, while it is up.
  standbyOf(deviceId: string): T | null {
    const link: T | null = this.slot.get(deviceId);
    return link !== null && takesStandby(link.peerCaps) ? link : null;
  }

  // A BLE link that came up while IP is up: parked beside it.
  park(link: T): void {
    this.slot.drain(link.peerDeviceId, link);
    this.host.log(`[ble] standby parked: ${this.host.label(link.peerDeviceId)}`);
  }

  // The same live line again on the peer's standby, if it qualifies.
  dualSend(deviceId: string, type: string, json: string): void {
    const standby: T | null = this.standbyOf(deviceId);
    if (standby !== null && dualSendable(type, json)) sendQuietly(standby, json);
  }

  // ip_lost from a peer, over any of its links: its IP link with that tag goes.
  ipLost(from: T, payload: string): void {
    const tag: string | null = parseIpLostTag(payload);
    const ip: T | undefined = this.host.mapLink(from.peerDeviceId);
    const id: string = this.host.label(from.peerDeviceId);
    if (tag === null || ip === undefined || ip.isBleLink || ip.isClosed || ip.sessionTag !== tag) {
      this.host.log(`[ble] ip_lost recv from ${id}: no IP link with that tag`);
      return;
    }
    this.host.log(`[ble] ip_lost recv from ${id}: closing IP`);
    this.toldByPeer.add(ip);
    ip.close();
  }

  // A line on a parked link, which only carries live lines (docs/ble-wire.md
  // §10.4). True: a delete, to be applied. A head is kept for promotion;
  // anything else is ignored.
  parkedMessage(link: T, type: string, payload: string): boolean {
    if (type === 'delete') return true;
    if (type === 'history_head') {
      this.heads.set(link, payload);
    } else {
      this.host.log(`ignored ${type} on a standby link from ${this.host.label(link.peerDeviceId)}`);
    }
    return false;
  }

  // The head the peer sent on `link` while it was parked, once.
  takeHead(link: T): string | undefined {
    const head: string | undefined = this.heads.get(link);
    this.heads.delete(link);
    return head;
  }

  // The map's IP link `gone` closed and `back` took its place. ip_lost goes
  // once unless the peer told us first. This side can't tell a socket error
  // from the peer's own close, so it sends it either way: one the peer did
  // not need names no IP link there and is ignored (docs/ble-wire.md §10.3).
  promoted(gone: T, back: T): void {
    const id: string = this.host.label(gone.peerDeviceId);
    this.host.log(`[ble] promoted: ${id}`);
    if (!this.toldByPeer.has(gone) && takesStandby(back.peerCaps)) {
      sendQuietly(back, ipLostLine(gone.sessionTag));
      this.host.log(`[ble] ip_lost sent to ${id}`);
    }
    this.toldByPeer.delete(gone);
  }

  // An IP link left the map with nothing to promote.
  ipGone(gone: T): void {
    this.toldByPeer.delete(gone);
  }

  // A link closed: nothing is kept for it.
  linkGone(link: T): void {
    this.heads.delete(link);
  }

  // IP silent while the standby still hears the peer: IP is closed, and its
  // teardown promotes the standby.
  private checkSilence(deviceId: string, standby: T): void {
    const ip: T | undefined = this.host.mapLink(deviceId);
    if (ip === undefined || ip.isBleLink || ip.isClosed) return;
    if (!ipLooksDead(ip.silentMs, standby.silentMs)) return;
    this.host.log(`[ble] IP to ${this.host.label(deviceId)} silent ${ip.silentMs} ms, standby alive: closing IP`);
    ip.close();
  }
}
