// BleKeyRing kept on disk, in app-sandboxed preferences like the passcode key
// (see PassphraseKeyStore.ets for why not HUKS). Loaded once; every change is
// written straight back. Everything else reads the ring in memory.

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BleKeyRing, BleKeyState, emptyKeyState } from './BleKeyRing';

const PREFERENCES_NAME = 'cliplink_ble_keys';
const STATE_KEY = 'state';

export function secureRandom(count: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(count).data;
}

function parseState(json: string): BleKeyState {
  try {
    const state: BleKeyState = JSON.parse(json) as BleKeyState;
    if (Array.isArray(state.self) && Array.isArray(state.peers)) return state;
  } catch (e) {
    // corrupt - start over; peers send their keys again at the next session
  }
  return emptyKeyState();
}

export class BleKeyStore {
  ring: BleKeyRing = new BleKeyRing(emptyKeyState());
  private prefs: preferences.Preferences | null = null;
  private loaded: boolean = false;
  private loading: Promise<void> | null = null;

  get isLoaded(): boolean {
    return this.loaded;
  }

  // Reads the stored keys once, and makes this device's first one if it has
  // none. Every call gets the same read.
  load(context: common.UIAbilityContext): Promise<void> {
    if (this.loading === null) this.loading = this.read(context);
    return this.loading;
  }

  // Waits for the read load() started: true once the keys are in memory,
  // false if it failed or never started.
  async ready(): Promise<boolean> {
    if (this.loading === null) return false;
    try {
      await this.loading;
    } catch (e) {
      return false;
    }
    return this.loaded;
  }

  private async read(context: common.UIAbilityContext): Promise<void> {
    this.prefs = await preferences.getPreferences(context, PREFERENCES_NAME);
    this.ring = new BleKeyRing(parseState(this.prefs.getSync(STATE_KEY, '{}') as string));
    this.loaded = true;
    if (this.ring.ensureOwn(secureRandom)) await this.save();
  }

  // Applies a change to the ring and writes it if it says it changed anything.
  async change(work: (ring: BleKeyRing) => boolean): Promise<boolean> {
    if (!this.loaded || !work(this.ring)) return false;
    await this.save();
    return true;
  }

  private async save(): Promise<void> {
    if (this.prefs === null) return;
    this.prefs.putSync(STATE_KEY, JSON.stringify(this.ring.state));
    await this.prefs.flush();
  }
}
