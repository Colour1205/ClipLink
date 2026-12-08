import { taskpool, util } from '@kit.ArkTS';
import { describe, it, expect } from '@ohos/hypium';
import { nativePbkdf2Works, pbkdf2Sha256Native, pbkdf2Sha256Sync } from '../../../main/ets/crypto/Pbkdf2';

// On-device only: the system crypto behaves differently per OS build, and
// the unit tests run on the host. PBKDF2-HMAC-SHA256 vectors, dkLen 32.
const V1 = '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b'; // "password","salt",1
const V4096 = 'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a'; // "password","salt",4096
const V210K = '9d5f68774306eaee6c79c5b4d3a263907f81c55d4daa1c50585e1e849065e090'; // "password","salt",210000 (hashlib)

const enc = util.TextEncoder.create('utf-8');
function bytes(s: string): Uint8Array { return enc.encodeInto(s); }
function hex(b: Uint8Array): string {
  let out = '';
  for (let i = 0; i < b.length; i++) out += (b[i] < 16 ? '0' : '') + b[i].toString(16);
  return out;
}

@Concurrent
function syncInWorker(p: Uint8Array, s: Uint8Array, c: number, n: number): Uint8Array {
  return pbkdf2Sha256Sync(p, s, c, n);
}

export default function pbkdf2DeviceTest() {
  describe('Pbkdf2Device', () => {
    it('nativeMatchesVectors', 0, async () => {
      expect(await nativePbkdf2Works()).assertTrue();
      expect(hex(await pbkdf2Sha256Native(bytes('password'), bytes('salt'), 1, 32))).assertEqual(V1);
      expect(hex(await pbkdf2Sha256Native(bytes('password'), bytes('salt'), 4096, 32))).assertEqual(V4096);
      expect(hex(await pbkdf2Sha256Native(bytes('password'), bytes('salt'), 210000, 32))).assertEqual(V210K);
    });
    it('syncMatchesVectors', 0, () => {
      expect(hex(pbkdf2Sha256Sync(bytes('password'), bytes('salt'), 1, 32))).assertEqual(V1);
      expect(hex(pbkdf2Sha256Sync(bytes('password'), bytes('salt'), 4096, 32))).assertEqual(V4096);
    });
    it('shortPasswordsImport', 0, () => {
      // The user's six-character passcode is what failed.
      expect(pbkdf2Sha256Sync(bytes('123456'), bytes('salt'), 1, 32).length).assertEqual(32);
      expect(pbkdf2Sha256Sync(bytes('x'), bytes('salt'), 1, 32).length).assertEqual(32);
    });
    it('workerLeavesCallerBytes', 0, async () => {
      const pw = bytes('password');
      const got = await taskpool.execute(syncInWorker, pw.slice(), bytes('salt'), 4096, 32) as Uint8Array;
      expect(hex(got)).assertEqual(V4096);
      expect(pw.length).assertEqual(8);
    });
  });
}
