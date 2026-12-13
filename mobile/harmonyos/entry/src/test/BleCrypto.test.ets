import { describe, it, expect } from '@ohos/hypium';
import { PeerBleKey, asciiBytes } from '../main/ets/ble/BleBytes';
import { CCCD_UUID, RX_UUID, SERVICE_UUID, TX_UUID, uuidLittleEndian } from '../main/ets/ble/BleUuids';
import { hmacSha256, sha256 } from '../main/ets/ble/Sha256';
import { advertToken, tokenMatches, tokenOf, tokenOwner } from '../main/ets/ble/AdvertToken';
import {
  buildC1, buildC2, buildP1, buildP2, isP2, readC1, readC2, readP1, P1Result
} from '../main/ets/ble/BleIdent';
import { AdvertVectors, IdentVectors, VECTORS, fromHex, toHex } from './BleVectors';

const A: AdvertVectors = VECTORS.advert;
const I: IdentVectors = VECTORS.ident;

// The advert token, Ident and the UUIDs against docs/ble-vectors.json.
export default function bleCryptoTest() {
  describe('BleCrypto', () => {
    it('sha256MatchesKnownAnswers', 0, () => {
      expect(toHex(sha256(asciiBytes(''))))
        .assertEqual('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(toHex(sha256(asciiBytes('abc'))))
        .assertEqual('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      // Two blocks (RFC 6234).
      expect(toHex(sha256(asciiBytes('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'))))
        .assertEqual('248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
    });

    it('hmacMatchesRfc4231Case2', 0, () => {
      expect(toHex(hmacSha256(asciiBytes('Jefe'), asciiBytes('what do ya want for nothing?'))))
        .assertEqual('5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
    });

    it('uuidsMatch', 0, () => {
      expect(SERVICE_UUID).assertEqual(VECTORS.uuids.service);
      expect(RX_UUID).assertEqual(VECTORS.uuids.rx);
      expect(TX_UUID).assertEqual(VECTORS.uuids.tx);
      expect(CCCD_UUID).assertEqual(VECTORS.uuids.cccd);
      expect(toHex(uuidLittleEndian(SERVICE_UUID))).assertEqual(VECTORS.uuids.service_le_hex);
    });

    it('advertBytesMatch', 0, () => {
      const le: string = toHex(uuidLittleEndian(SERVICE_UUID));
      expect('020106' + '1107' + le).assertEqual(A.primary);
      expect('1721' + le + A.service_data_value).assertEqual(A.scan_response);
    });

    it('tokenMatchesVector', 0, () => {
      const token: Uint8Array = advertToken(fromHex(A.key), fromHex(A.salt));
      expect(toHex(token)).assertEqual(A.token);
      expect(toHex(token)).assertEqual(A.service_data_value);
      expect(tokenMatches(token, fromHex(A.key))).assertTrue();
      expect(tokenMatches(token, fromHex(A.non_matching_key))).assertFalse();
    });

    it('tokenOwnerTriesEveryKey', 0, () => {
      const token: Uint8Array = fromHex(A.token);
      expect(tokenOwner(token, [
        { deviceId: 'other', key: fromHex(A.non_matching_key) },
        { deviceId: 'pc', key: fromHex(A.key) },
      ])).assertEqual('pc');
      expect(tokenOwner(token, [{ deviceId: 'other', key: fromHex(A.non_matching_key) }])).assertNull();
    });

    it('serviceDataOtherThanSixBytesIsTokenless', 0, () => {
      expect(tokenOf(null)).assertNull();
      expect(tokenOf(fromHex('a1b2c36a8b'))).assertNull();
      expect(tokenOf(fromHex('a1b2c36a8b7600'))).assertNull();
      expect(toHex(tokenOf(fromHex(A.token)) as Uint8Array)).assertEqual(A.token);
    });

    it('identMessagesMatchVectors', 0, () => {
      const nc: Uint8Array = fromHex(I.nc);
      const np: Uint8Array = fromHex(I.np);
      expect(toHex(buildC1(nc))).assertEqual(I.c1);
      expect(toHex(buildP1(fromHex(I.k_peripheral), nc, np))).assertEqual(I.p1);
      expect(toHex(buildC2(fromHex(I.k_central), np, nc))).assertEqual(I.c2);
      expect(toHex(buildP2())).assertEqual(I.p2);
      expect(toHex(buildP1(fromHex(I.k_stranger), nc, np))).assertEqual(I.p1_with_stranger_key);
      expect(toHex(buildC2(fromHex(I.k_stranger), np, nc))).assertEqual(I.c2_with_stranger_key);
      expect(I.c1 + I.c2).assertEqual(I.central_stream_bytes);
      expect(I.p1 + I.p2).assertEqual(I.peripheral_stream_bytes);
    });

    it('centralIdentifiesThePeripheral', 0, () => {
      const nc: Uint8Array = fromHex(I.nc);
      const found: P1Result | null = readP1(fromHex(I.p1), nc, [
        { deviceId: 'stranger', key: fromHex(I.k_stranger) },
        { deviceId: 'phone', key: fromHex(I.k_peripheral) },
      ]);
      expect(found === null).assertFalse();
      expect((found as P1Result).deviceId).assertEqual('phone');
      expect(toHex((found as P1Result).np)).assertEqual(I.np);
      expect(readP1(fromHex(I.p1_with_stranger_key), nc, [{ deviceId: 'phone', key: fromHex(I.k_peripheral) }]))
        .assertNull();
      // Wrong type byte.
      expect(readP1(fromHex('03' + I.p1.substring(2)), nc, [{ deviceId: 'phone', key: fromHex(I.k_peripheral) }]))
        .assertNull();
    });

    it('peripheralIdentifiesTheCentral', 0, () => {
      const nc: Uint8Array = readC1(fromHex(I.c1)) as Uint8Array;
      expect(toHex(nc)).assertEqual(I.nc);
      expect(readC1(fromHex(I.c2))).assertNull();
      const keys: PeerBleKey[] = [{ deviceId: 'pc', key: fromHex(I.k_central) }];
      expect(readC2(fromHex(I.c2), fromHex(I.np), nc, keys)).assertEqual('pc');
      expect(readC2(fromHex(I.c2_with_stranger_key), fromHex(I.np), nc, keys)).assertNull();
      expect(isP2(fromHex(I.p2))).assertTrue();
      expect(isP2(fromHex('0400'))).assertFalse();
    });
  });
}
