// PBKDF2-HMAC-SHA256, two ways.
//
// pbkdf2Sha256Native is the system's own (cryptoFramework.createKdf). It
// failed on an early OS beta (code 401, "build context fail", see README.md)
// but works on current builds: byte-exact against RFC test vectors and
// Python's hashlib at 210,000 rounds, in about a quarter of a second, and
// off the UI thread. nativePbkdf2Works checks it once per run against a
// known answer before it is trusted.
//
// pbkdf2Sha256Sync is the fallback, built on cryptoFramework's HMAC:
// DK = T_1 || T_2 || ... ; T_i = U_1 xor U_2 xor ... xor U_c ;
// U_1 = HMAC(P, S || INT_32_BE(i)) ; U_j = HMAC(P, U_{j-1}).
// Verified byte-exact against a .NET reference at 1,000 and 210,000 rounds.
// Fully synchronous, so it can run as a plain TaskPool function: an async
// one there failed with "Can't return Promise in pending state".

import { cryptoFramework } from '@kit.CryptoArchitectureKit';

function xorInPlace(a: Uint8Array, b: Uint8Array): void {
  for (let i = 0; i < a.length; i++) {
    a[i] = a[i] ^ b[i];
  }
}

function int32BE(n: number): Uint8Array {
  return new Uint8Array([(n >>> 24) & 0xff, (n >>> 16) & 0xff, (n >>> 8) & 0xff, n & 0xff]);
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

// The SymKey is converted once and reused across every round; only the
// message changes. Sync Mac calls: at 210,000 rounds x 3 calls the async
// versions' per-call bridge overhead is what made this look stuck. It blocks
// its thread for seconds, so PassphraseKeyStore runs it in a TaskPool worker.
export function pbkdf2Sha256Sync(password: Uint8Array, salt: Uint8Array, iterations: number, keyLenBytes: number): Uint8Array {
  const hLen = 32; // SHA-256 output size
  const blockCount = Math.ceil(keyLenBytes / hLen);

  const symKey = cryptoFramework.createSymKeyGenerator('HMAC').convertKeySync({ data: password });
  const mac = cryptoFramework.createMac('SHA256');

  const dk = new Uint8Array(blockCount * hLen);
  for (let blockIndex = 1; blockIndex <= blockCount; blockIndex++) {
    mac.initSync(symKey);
    mac.updateSync({ data: concatBytes(salt, int32BE(blockIndex)) });
    let u = mac.doFinalSync().data;
    const t = new Uint8Array(u);
    for (let iter = 2; iter <= iterations; iter++) {
      mac.initSync(symKey);
      mac.updateSync({ data: u });
      u = mac.doFinalSync().data;
      xorInPlace(t, u);
    }
    dk.set(t, (blockIndex - 1) * hLen);
  }
  return dk.slice(0, keyLenBytes);
}

export async function pbkdf2Sha256Native(password: Uint8Array, salt: Uint8Array, iterations: number, keyLenBytes: number): Promise<Uint8Array> {
  const spec: cryptoFramework.PBKDF2Spec = {
    algName: 'PBKDF2', password: password, salt: salt, iterations: iterations, keySize: keyLenBytes
  };
  const out: cryptoFramework.DataBlob = await cryptoFramework.createKdf('PBKDF2|SHA256').generateSecret(spec);
  return out.data;
}

// "password" / "salt", 1 round, 32 bytes (RFC 7914 section 11's inputs).
const KNOWN_PASSWORD: Uint8Array = new Uint8Array([0x70, 0x61, 0x73, 0x73, 0x77, 0x6f, 0x72, 0x64]);
const KNOWN_SALT: Uint8Array = new Uint8Array([0x73, 0x61, 0x6c, 0x74]);
const KNOWN_KEY: number[] = [
  0x12, 0x0f, 0xb6, 0xcf, 0xfc, 0xf8, 0xb3, 0x2c, 0x43, 0xe7, 0x22, 0x52, 0x56, 0xc4, 0xf8, 0x37,
  0xa8, 0x65, 0x48, 0xc9, 0x2c, 0xcc, 0x35, 0x48, 0x08, 0x05, 0x98, 0x7c, 0xb7, 0x0b, 0xe1, 0x7b];

let nativeVerdict: Promise<boolean> | null = null;

// Whether the system PBKDF2 is there and gives the known answer. Asked once per run.
export function nativePbkdf2Works(): Promise<boolean> {
  if (nativeVerdict === null) {
    nativeVerdict = pbkdf2Sha256Native(KNOWN_PASSWORD, KNOWN_SALT, 1, 32)
      .then((key: Uint8Array) => key.length === KNOWN_KEY.length && KNOWN_KEY.every((b: number, i: number) => key[i] === b))
      .catch(() => false);
  }
  return nativeVerdict;
}
