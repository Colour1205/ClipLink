import { describe, it, expect } from '@ohos/hypium';
import { tokenInRaw } from '../main/ets/ble/AdvertParse';
import { ScanSeen, ScanVerdict, acceptScan } from '../main/ets/ble/ScanAccept';
import { fromHex, toHex } from './BleVectors';

const TOKEN: string = 'a1b2c3d4e5f6';
const CLIPLINK_LE: string = '69fe7bab6424549a0946c4e600000681';
// A PC advert as Windows put it on air (flags, 0x180A, another app's 128-bit
// UUID, no ClipLink UUID) plus ClipLink service data, then the scan response.
const PC_ADVERT: string = '02011a' + '03030a18' + '1107' + '24e67fa88ab71c8e7d423e7ecd501d3e' +
  '1721' + CLIPLINK_LE + TOKEN + '0709' + '4445534b544f50';

function seen(raw: string, connectable: boolean = true, uuids: string[] = []): ScanSeen {
  return { connectable: connectable, raw: fromHex(raw), serviceData: undefined, serviceUuids: uuids };
}

function tokenHex(verdict: ScanVerdict | null): string {
  return verdict === null ? 'ignored' : (verdict.token === null ? 'tokenless' : toHex(verdict.token));
}

export default function bleScanTest() {
  describe('BleScan', () => {
    it('readsTheTokenFromACapturedPcAdvert', 0, () => {
      expect(toHex(tokenInRaw(fromHex(PC_ADVERT)) ?? new Uint8Array(0))).assertEqual(TOKEN);
    });

    it('ignoresServiceDataOfTheWrongLengthOrUuid', 0, () => {
      expect(tokenInRaw(fromHex('1621' + CLIPLINK_LE + 'a1b2c3d4e5'))).assertNull();
      expect(tokenInRaw(fromHex('1721' + '24e67fa88ab71c8e7d423e7ecd501d3e' + TOKEN))).assertNull();
    });

    it('acceptsAConnectablePcAdvertWithItsToken', 0, () => {
      expect(tokenHex(acceptScan(seen(PC_ADVERT)))).assertEqual(TOKEN);
    });

    it('ignoresANonConnectableAdvertEvenWithAToken', 0, () => {
      expect(tokenHex(acceptScan(seen(PC_ADVERT, false)))).assertEqual('ignored');
    });

    it('acceptsATokenlessAdvertThatListsClipLink', 0, () => {
      const listed: ScanSeen = seen('02011a', true, ['81060000-E6C4-4609-9A54-2464AB7BFE69']);
      expect(tokenHex(acceptScan(listed))).assertEqual('tokenless');
    });

    it('ignoresAnAdvertWithNoClipLinkSign', 0, () => {
      expect(tokenHex(acceptScan(seen('02011a03030a18', true, ['0000180a-0000-1000-8000-00805f9b34fb'])))).assertEqual('ignored');
    });

    it('readsTheRawBytesOverAMislabelledServiceDataMap', 0, () => {
      const map: Map<string, Uint8Array> = new Map<string, Uint8Array>();
      map.set('81060000-0000-1000-8000-00805F9B34FB', fromHex(TOKEN));
      const result: ScanSeen = { connectable: true, raw: fromHex(PC_ADVERT), serviceData: map, serviceUuids: undefined };
      expect(tokenHex(acceptScan(result))).assertEqual(TOKEN);
    });
  });
}
