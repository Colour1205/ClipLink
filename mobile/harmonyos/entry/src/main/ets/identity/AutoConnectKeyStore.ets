import { common } from '@kit.AbilityKit';
import { PassphraseKeyStore } from './PassphraseKeyStore';

// The passcode store as everything that proves or checks the passcode sees
// it (beacon proof, handshake proof, auto-trust): with Auto connect off it
// has no key, exactly as if none were set. The stored passcode itself is
// untouched, and hasPassphrase still tells the settings page it is there.
export class AutoConnectKeyStore extends PassphraseKeyStore {
  enabled: boolean = false;

  async getKey(context: common.UIAbilityContext): Promise<Uint8Array | null> {
    if (!this.enabled) return null;
    return super.getKey(context);
  }
}
