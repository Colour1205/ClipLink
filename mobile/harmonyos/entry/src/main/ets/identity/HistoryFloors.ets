// The floor of each legacy-25 peer (see networking/PeerCaps.ets): the newest
// time (Unix ms) among the items removed here because that peer deleted
// them. A head to that peer leaves out everything at or before it, so the
// items the peer cleared are not offered back to it. Kept across restarts,
// next to the trust store, as one JSON object { deviceId: millis }.

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const PREFERENCES_NAME = 'cliplink_history_floors';
const FLOORS_KEY = 'floors';

// Where the floors are read from and written to.
export interface FloorsBackend {
  read: () => Promise<string>;
  write: (json: string) => Promise<void>;
}

export function preferencesFloors(context: common.UIAbilityContext): FloorsBackend {
  const open = (): Promise<preferences.Preferences> => preferences.getPreferences(context, PREFERENCES_NAME);
  return {
    read: async (): Promise<string> => (await open()).getSync(FLOORS_KEY, '{}') as string,
    write: async (json: string): Promise<void> => {
      const prefs: preferences.Preferences = await open();
      prefs.putSync(FLOORS_KEY, json);
      await prefs.flush();
    },
  };
}

// The floors in stored text, or none when it is not a JSON object. Values
// that are not positive finite numbers are dropped.
export function parseFloors(json: string): Map<string, number> {
  const floors: Map<string, number> = new Map<string, number>();
  let raw: Record<string, Object>;
  try {
    raw = JSON.parse(json) as Record<string, Object>;
  } catch (e) {
    return floors;
  }
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return floors;
  for (const id of Object.keys(raw)) {
    const value: Object = raw[id];
    if (typeof value === 'number' && isFinite(value as number) && (value as number) > 0) floors.set(id, value as number);
  }
  return floors;
}

export function floorsJson(floors: Map<string, number>): string {
  const raw: Record<string, number> = {};
  floors.forEach((millis: number, id: string) => { raw[id] = millis; });
  return JSON.stringify(raw);
}

export class HistoryFloors {
  private backend: FloorsBackend;
  private floors: Map<string, number> | null = null;
  // Every change runs one at a time, so two never write over each other.
  private chain: Promise<void> = Promise.resolve();

  constructor(backend: FloorsBackend) {
    this.backend = backend;
  }

  private async loaded(): Promise<Map<string, number>> {
    if (this.floors === null) {
      let json: string = '{}';
      try {
        json = await this.backend.read();
      } catch (e) {
        // unreadable: no floors, as on a fresh install
      }
      if (this.floors === null) this.floors = parseFloors(json);
    }
    return this.floors;
  }

  private serialized(work: (floors: Map<string, number>) => boolean): Promise<void> {
    const result: Promise<void> = this.chain.then(async (): Promise<void> => {
      const floors: Map<string, number> = await this.loaded();
      if (work(floors)) await this.backend.write(floorsJson(floors));
    });
    this.chain = result.catch(() => {});
    return result;
  }

  // The peer's floor, or 0 when it has none.
  async get(id: string): Promise<number> {
    await this.chain;
    return (await this.loaded()).get(id) ?? 0;
  }

  // Raises the peer's floor to `millis` (never lowers it).
  raise(id: string, millis: number): Promise<void> {
    return this.serialized((floors: Map<string, number>): boolean => {
      if (!(millis > 0) || millis <= (floors.get(id) ?? 0)) return false;
      floors.set(id, millis);
      return true;
    });
  }

  // The peer upgraded, or was removed: its floor goes.
  drop(id: string): Promise<void> {
    return this.serialized((floors: Map<string, number>): boolean => floors.delete(id));
  }
}
