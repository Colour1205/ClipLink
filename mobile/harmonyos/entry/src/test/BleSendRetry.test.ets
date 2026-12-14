import { describe, it, expect } from '@ohos/hypium';
import { PacketPipe } from '../main/ets/ble/PacketPipe';
import { BleStream } from '../main/ets/ble/BleStream';
import { WritePacer } from '../main/ets/ble/WritePacer';

// A pipe whose radio refuses the sends `refuses` says no to, as HarmonyOS
// did under a burst in the sim-loss field test. Taken packets are kept.
class RefusingPipe implements PacketPipe {
  taken: Uint8Array[] = [];
  tries: number = 0;
  refuses: (tryNumber: number, packet: Uint8Array) => boolean = () => false;
  dropped: boolean = false;

  send(packet: Uint8Array): Promise<void> {
    this.tries++;
    if (this.refuses(this.tries, packet)) return Promise.reject(new Error('refused'));
    this.taken.push(packet.slice());
    return Promise.resolve();
  }

  valueBytes(): number {
    return 20;
  }

  onPacket(callback: (packet: Uint8Array) => void): void {}

  onDrop(callback: () => void): void {}

  drop(): void {
    this.dropped = true;
  }

  dataSeqs(): number[] {
    return this.taken.filter((p: Uint8Array) => (p[0] & 0xc0) === 0).map((p: Uint8Array) => p[0] & 0x3f);
  }
}

function bytes(n: number): Uint8Array {
  const out: Uint8Array = new Uint8Array(n);
  for (let i = 0; i < n; i++) out[i] = i & 0xff;
  return out;
}

async function failed(write: Promise<void>): Promise<boolean> {
  try {
    await write;
    return false;
  } catch (e) {
    return true;
  }
}

// docs/ble-wire.md §6 has no retransmit: a sender never skips a sequence
// number. Refused packets go again; if they keep being refused, the stream
// ends rather than going on with a hole.
export default function bleSendRetryTest() {
  describe('BleSendRetry', () => {
    it('aRefusedPacketGoesAgainUnderItsOwnSequence', 0, async () => {
      const pipe: RefusingPipe = new RefusingPipe();
      pipe.refuses = (tryNumber: number) => tryNumber === 2 || tryNumber === 3;
      const stream: BleStream = new BleStream(pipe, Date.now, { pauseMs: 1, giveUpMs: 1000 });

      await stream.write(bytes(95)); // 5 packets of 19
      await stream.write(bytes(19));

      expect(pipe.dataSeqs().join(',')).assertEqual('0,1,2,3,4,5');
      expect(stream.isEnded).assertFalse();
      stream.close();
    });

    it('aPacketRefusedTooLongEndsTheStreamAndLaterLinesFail', 0, async () => {
      const pipe: RefusingPipe = new RefusingPipe();
      pipe.refuses = (tryNumber: number, packet: Uint8Array) => tryNumber > 1 && (packet[0] & 0xc0) === 0;
      const stream: BleStream = new BleStream(pipe, Date.now, { pauseMs: 2, giveUpMs: 20 });

      expect(await failed(stream.write(bytes(40)))).assertTrue();
      expect(stream.isEnded).assertTrue();
      expect(stream.endedBy?.by).assertEqual('self');
      expect(await failed(stream.write(bytes(5)))).assertTrue();
      expect(pipe.dataSeqs().join(',')).assertEqual('0');
    });

    it('thePacerSpacesABurstAndLetsAnIdleWriteGoAtOnce', 0, async () => {
      let clock: number = 1000;
      const slept: number[] = [];
      const pacer: WritePacer = new WritePacer(15, () => clock, (ms: number) => {
        slept.push(ms);
        clock += ms;
        return Promise.resolve();
      });

      await pacer.wait();
      await pacer.wait();
      clock += 4;
      await pacer.wait();
      clock += 100;
      await pacer.wait();

      expect(slept.join(',')).assertEqual('15,11');
    });
  });
}
