// BleAddressBook kept in app-sandboxed preferences. Null when they can't be
// opened: the book then lasts for the run only.

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BookStore } from './BleAddressBook';

const PREFERENCES_NAME: string = 'cliplink_ble_book';
const ENTRIES_KEY: string = 'entries';

export function preferencesBookStore(context: common.UIAbilityContext): BookStore | null {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
    const store: BookStore = {
      read: (): string => prefs.getSync(ENTRIES_KEY, '[]') as string,
      write: (json: string): void => {
        prefs.putSync(ENTRIES_KEY, json);
        prefs.flush().catch(() => { /* kept in memory; written with the next change */ });
      },
    };
    return store;
  } catch (e) {
    return null;
  }
}
