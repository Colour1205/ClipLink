// Runs the BLE fallback while the app is in the foreground
// (docs/ble-v2-plan.md §2, §3): counts candidates, switches the scan to
// match, dials what the scan finds (a Windows PC's advert, mostly), and hands
// each identified link to the app, which keeps it beside IP as a standby or
// uses it in place of IP. The advert and GATT server are the secondary path,
// on the old quiet-clock rule (docs/ble-fallback-design.md §1): they identify
// the centrals that come in. Stopped in the background like TCP; Bluetooth
// switching off and on rebuilds the radio parts.

import { access } from '@kit.ConnectivityKit';
import { PeerBleKey } from './BleBytes';
import { BleHost } from './BleHost';
import { Startable } from './BleGate';
import { BleRadio } from './BleRadio';
import { BleSighting } from './BleScanner';
import { ServerPipe } from './BleGattServer';
import { IdentKeys, RandomBytes } from './IdentExchange';
import { IdentifiedLink, SetupResult, acceptAndIdent, dialAndIdent } from './BleLinkSetup';
import { BleStream } from './BleStream';
import { tokenOwner } from './AdvertToken';
import { BleTrace } from './BleTrace';
import { traceMatch } from './BleMatchTrace';
import { BleAddressBook } from './BleAddressBook';
import { CandidateChecks, TokenlessDial, centralCandidates, tokenDialNow, tokenlessDial } from './BleCandidates';
import { BleKeyRing } from '../identity/BleKeyRing';
import { BleFallback } from '../networking/BleFallback';
import { BleBackoff } from '../networking/BleBackoff';
import { BleScanDuty } from '../networking/BleScanDuty';
import { DialFallback } from '../networking/DialFallback';
import { TokenlessBudget } from '../networking/TokenlessBudget';

const EVALUATE_EVERY_MS: number = 2000;

// The keys of devices trusted now, the likely peer's first. A record that
// outlived its device's trust never identifies anyone.
function keysFor(ring: BleKeyRing, own: Uint8Array, trusted: string[], first: string | null): IdentKeys {
  const all: PeerBleKey[] = ring.peerKeys().filter((k: PeerBleKey) => trusted.includes(k.deviceId));
  const front: PeerBleKey[] = all.filter((k: PeerBleKey) => k.deviceId === first);
  const rest: PeerBleKey[] = all.filter((k: PeerBleKey) => k.deviceId !== first);
  return { own: own, peers: front.concat(rest) };
}

export class BleController implements Startable {
  private host: BleHost;
  private ring: () => BleKeyRing;
  private random: RandomBytes;
  private radio: BleRadio;
  private fallback: BleFallback = new BleFallback();
  private backoff: BleBackoff = new BleBackoff();
  private duty: BleScanDuty = new BleScanDuty();
  private dialFallback: DialFallback = new DialFallback();
  private tokenless: TokenlessBudget = new TokenlessBudget();
  private book: BleAddressBook;
  private checks: CandidateChecks;
  private candidates: string[] = [];
  private started: boolean = false;
  // Bumped by every start and stop: work that began in an earlier run stops
  // at its next step and undoes what it set up.
  private generation: number = 0;
  private dialing: boolean = false;
  // This phone's own advert is on air, as of the last match.
  private advertising: boolean = false;
  private evaluating: boolean = false;
  private timer: number = -1;
  private setups: Set<SetupResult> = new Set<SetupResult>();
  private onRadioState = (state: access.BluetoothState): void => { this.radioChanged(state); };
  private trace: BleTrace;

  constructor(host: BleHost, ring: () => BleKeyRing, random: RandomBytes, book: BleAddressBook = new BleAddressBook()) {
    this.host = host;
    this.ring = ring;
    this.random = random;
    this.book = book;
    this.checks = {
      hasBothKeys: (id: string): boolean => this.ring().hasBothKeys(id),
      backedOff: (id: string): boolean => this.backoff.isBackedOff(id),
      hasBleLink: (id: string): boolean => this.host.hasBleLink(id),
      refusesStandby: (id: string): boolean => this.host.refusesStandby(id),
    };
    this.trace = new BleTrace(host.log);
    this.radio = new BleRadio(random, (what: string, e: Error) => host.log(`ble ${what}: ${e.message}`), host.log);
    this.radio.scanner.onSighting((s: BleSighting) => { void this.sighted(s); });
    this.radio.server.onCentral((pipe: ServerPipe) => { void this.accept(pipe); });
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    this.generation++;
    this.fallback.start();
    this.trace.reset();
    try {
      access.on('stateChange', this.onRadioState);
    } catch (e) {
      // no Bluetooth here: evaluate finds the radio off every time
    }
    this.timer = setInterval(() => { void this.evaluate(); }, EVALUATE_EVERY_MS);
    void this.evaluate();
  }

  stop(): void {
    if (!this.started) return;
    this.started = false;
    this.generation++;
    clearInterval(this.timer);
    this.timer = -1;
    try {
      access.off('stateChange', this.onRadioState);
    } catch (e) {
      // never subscribed
    }
    this.endLinks();
    void this.radio.stop();
  }

  // From SyncManager: the peer's first link came up, or its last went.
  linkChanged(deviceId: string, up: boolean, ble: boolean): void {
    this.trace.line(`ble: link ${this.trace.id(deviceId)} ${up ? 'up' : 'down'} ble=${ble}`);
    if (up) {
      this.fallback.linkUp(deviceId);
      this.dialFallback.connected(deviceId);
    } else {
      this.fallback.linkDown(deviceId, ble);
      this.dialAgainNow();
    }
  }

  // A BLE link to the peer closed, in the map or standing by.
  bleLinkClosed(deviceId: string): void {
    this.fallback.bleClosed(deviceId);
    this.dialAgainNow();
  }

  // Removed or blocked: its addresses are forgotten.
  peerRemoved(deviceId: string): void {
    this.book.forget(deviceId);
  }

  // A link was lost: the scan runs flat out from now, and candidates are
  // counted now rather than at the next tick.
  private dialAgainNow(): void {
    this.duty.urgent();
    void this.evaluate();
  }

  // An IP dial to a trusted peer found nobody there.
  ipFailed(deviceId: string): void {
    this.fallback.ipFailed(deviceId);
  }

  // Keys or acks changed: candidates are counted again now, not at the next tick.
  keysChanged(): void {
    void this.evaluate();
  }

  // Still the run that began at `generation`.
  private live(generation: number): boolean {
    return this.started && this.generation === generation;
  }

  private radioOn(): boolean {
    try {
      return access.getState() === access.BluetoothState.STATE_ON;
    } catch (e) {
      return false;
    }
  }

  private radioChanged(state: access.BluetoothState): void {
    if (state === access.BluetoothState.STATE_ON) {
      void this.evaluate();
    } else if (state === access.BluetoothState.STATE_TURNING_OFF || state === access.BluetoothState.STATE_OFF) {
      this.endLinks();
      void this.radio.stop(true);
    }
  }

  private async evaluate(): Promise<void> {
    if (!this.started || this.evaluating) return;
    if (!this.radioOn()) {
      this.trace.changed('radio', 'ble: radio off');
      return;
    }
    this.trace.changed('radio', 'ble: radio on');
    this.evaluating = true;
    try {
      await this.match();
    } finally {
      this.evaluating = false;
    }
  }

  // Counts candidates and sets the scan to match; the advert follows the
  // old quiet-clock rule.
  private async match(): Promise<void> {
    const run: number = this.generation;
    const ring: BleKeyRing = this.ring();
    const trusted: string[] = await this.host.trustedPeers();
    if (!this.live(run)) return;
    this.candidates = centralCandidates(trusted, this.checks);
    const quiet: boolean = trusted.some((id: string) => ring.hasBothKeys(id) && this.fallback.isQuiet(id)
      && !this.backoff.isBackedOff(id) && !this.host.hasLink(id));
    const advert: Uint8Array | null = quiet ? ring.ownInUse() : null;
    this.advertising = advert !== null;
    await this.radio.advertise(advert, this.dialing);
    if (!this.live(run)) return;
    const scan: boolean = this.duty.wanted(this.candidates.length > 0) && !this.dialing;
    traceMatch(this.trace, { trusted: trusted, candidates: this.candidates, advert: advert !== null, scan: scan },
      ring, this.checks);
    await this.radio.scan(scan);
  }

  private async sighted(sighting: BleSighting): Promise<void> {
    this.traceSighting(sighting);
    if (!this.started || this.dialing || this.candidates.length === 0) return;
    if (this.backoff.isAddressQuiet(sighting.deviceId)) return;
    const ring: BleKeyRing = this.ring();
    const keys: PeerBleKey[] = ring.peerKeys().filter((k: PeerBleKey) => this.candidates.includes(k.deviceId));
    if (sighting.token === null) {
      // Tokenless (a Windows PC): an address Ident proved before is dialled
      // as its owner at once; an unknown one within the budget, and Ident says
      // who it is.
      const verdict: TokenlessDial = tokenlessDial(sighting.deviceId, this.candidates, this.book, this.tokenless);
      if (!verdict.dial) return;
      this.duty.hit();
      await this.dial(sighting.deviceId, verdict.owner);
      return;
    }
    const owner: string | null = tokenOwner(sighting.token, keys);
    if (owner === null) return;
    this.tokenless.tokenSeen();
    this.duty.hit();
    const due = (id: string): boolean => this.dialFallback.due(id);
    if (!tokenDialNow(owner, this.host.ownDeviceId(), this.advertising, due)) return;
    await this.dial(sighting.deviceId, owner);
  }

  // Each address at most once per 10 s, for the log.
  private sightingsLogged: Map<string, number> = new Map<string, number>();

  private traceSighting(sighting: BleSighting): void {
    const last: number | undefined = this.sightingsLogged.get(sighting.deviceId);
    if (last !== undefined && sighting.at - last < 10000) return;
    if (this.sightingsLogged.size > 64) this.sightingsLogged.clear();
    this.sightingsLogged.set(sighting.deviceId, sighting.at);
    this.trace.line(`ble saw ${sighting.deviceId} token=${sighting.token === null ? 'n' : 'y'} candidates=${this.candidates.length} dialing=${this.dialing}`);
  }

  private async dial(address: string, expected: string | null): Promise<void> {
    const run: number = this.generation;
    const own: Uint8Array | null = this.ring().ownInUse();
    if (own === null || (expected !== null && !this.host.reserveBle(expected))) return;
    this.dialing = true;
    this.trace.line(`ble dial ${address} target=${expected === null ? 'unknown' : this.trace.id(expected)}`);
    try {
      await this.radio.scan(false);
      const trusted: string[] = await this.host.trustedPeers();
      if (!this.live(run)) return;
      const keys: IdentKeys = keysFor(this.ring(), own, trusted, expected);
      const dialer = (a: string, k: IdentKeys, r: RandomBytes, res: SetupResult): Promise<SetupResult> =>
        dialAndIdent(a, k, r, res, this.host.log);
      let result: SetupResult = await this.setUp(dialer, address, keys);
      this.traceSetup('dial', address, result);
      if (result.failure === 'connect' && expected !== null && this.live(run) && this.backoff.connectFailed(expected)) {
        // One retry at once; a second failure in a row counts.
        result = await this.setUp(dialer, address, keys);
        this.traceSetup('dial', address, result);
        if (result.failure === 'connect') this.backoff.connectFailed(expected);
      }
      if (!this.live(run)) {
        result.link?.adapter.close();
        return;
      }
      if (result.failure === 'connect' || result.failure === 'cancelled') return;
      if (expected !== null) this.backoff.connectWorked(expected);
      const link: IdentifiedLink | null = result.link;
      if (link === null) {
        this.backoff.quietAddress(address);
        // Only a device P1 proved to be there counts a failure: a stranger
        // replaying a peer's token must not back that peer off.
        if (result.matched !== null) this.backoff.countFailure(result.matched);
        return;
      }
      this.book.learn(address, link.deviceId);
      const reserved: boolean = link.deviceId === expected || this.host.reserveBle(link.deviceId);
      if (!reserved || this.host.hasBleLink(link.deviceId) || this.host.refusesStandby(link.deviceId)) {
        this.trace.line(`ble dial ${address}: dropped, ${this.trace.id(link.deviceId)} needs no BLE link or is being dialled`);
        link.adapter.close();
        if (reserved && link.deviceId !== expected) this.host.releaseBle(link.deviceId);
        return;
      }
      await this.handOver(result, link, true, run);
      if (link.deviceId !== expected) this.host.releaseBle(link.deviceId);
    } finally {
      if (expected !== null) this.host.releaseBle(expected);
      this.dialing = false;
    }
  }

  private async accept(pipe: ServerPipe): Promise<void> {
    const run: number = this.generation;
    this.trace.line(`ble server: central ${pipe.deviceId} connected`);
    void pipe.subscribed.then((yes: boolean) => {
      this.trace.line(`ble server: central ${pipe.deviceId} ${yes ? 'subscribed' : 'left unsubscribed'}`);
    });
    const own: Uint8Array | null = this.ring().ownInUse();
    const trusted: string[] = own === null ? [] : await this.host.trustedPeers();
    if (!this.live(run) || own === null) {
      pipe.drop();
      return;
    }
    const result: SetupResult = await this.setUp(
      (_: string, keys: IdentKeys, random: RandomBytes, r: SetupResult) => acceptAndIdent(pipe, keys, random, r),
      pipe.deviceId, keysFor(this.ring(), own, trusted, null));
    this.traceSetup('accept', pipe.deviceId, result);
    if (result.link === null) return;
    if (!this.live(run)) {
      result.link.adapter.close();
      return;
    }
    await this.handOver(result, result.link, false, run);
  }

  private async setUp(run: (address: string, keys: IdentKeys, random: RandomBytes, result: SetupResult) => Promise<SetupResult>,
    address: string, keys: IdentKeys): Promise<SetupResult> {
    const result: SetupResult = new SetupResult();
    this.setups.add(result);
    try {
      return await run(address, keys, this.random, result);
    } finally {
      if (result.link === null) this.setups.delete(result);
    }
  }

  // The handshake runs; the stream stays tracked until it ends, so a stop
  // ends it with the rest.
  private async handOver(result: SetupResult, link: IdentifiedLink, dialer: boolean, run: number): Promise<void> {
    const stream: BleStream | null = result.stream;
    stream?.onEnd(() => { this.setups.delete(result); });
    if (!this.live(run)) {
      link.adapter.close();
      return;
    }
    const ok: boolean = await this.host.openLink(link.adapter, link.deviceId, dialer);
    if (!this.live(run)) {
      // Stopped during the handshake: the stop ended the stream, so the link
      // it registered (if any) closes with it.
      link.adapter.close();
      return;
    }
    if (ok) {
      this.backoff.succeeded(link.deviceId);
    } else {
      link.adapter.close();
      this.backoff.countFailure(link.deviceId);
    }
  }

  private traceSetup(role: string, address: string, result: SetupResult): void {
    const link: IdentifiedLink | null = result.link;
    const outcome: string = link !== null ? `ok ${this.trace.id(link.deviceId)}` : `fail ${result.failure ?? 'unknown'}`;
    this.trace.line(`ble ident: ${outcome} (${role} ${address})`);
  }

  // Setups under way stop, and the links already up close (docs/ble-v2-plan.md §3.3).
  private endLinks(): void {
    this.setups.forEach((setup: SetupResult) => setup.cancel());
    this.setups.clear();
    this.host.closeBleLinks();
  }
}
