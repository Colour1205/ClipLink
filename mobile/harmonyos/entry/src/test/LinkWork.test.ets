import { describe, it, expect } from '@ohos/hypium';
import { AckTimers, AckWindow, ChunkSender, HandedChunk, PumpEnd, pumpChunks } from '../main/ets/networking/FileFlow';
import { CuttableSender, OutgoingStream, OutgoingStreams } from '../main/ets/networking/OutgoingStreams';
import { orderRuleCovers } from '../main/ets/networking/SenderOrder';
import { BLE_STANDBY_CAP } from '../main/ets/networking/PeerCaps';
import { EntryBatch } from '../main/ets/crypto/EntryBatch';

// Timers that never fire: a wait for room ends only on an ack or a cut.
class StillTimers implements AckTimers {
  start(callback: () => void, ms: number): number {
    return 1;
  }

  stop(id: number): void {
  }
}

// `total` chunks, each written at once; `onSend` runs after each hand-over.
class CountingSender implements ChunkSender {
  sent: number = 0;
  private readonly total: number;
  onSend: (index: number) => void = () => {};

  constructor(total: number) {
    this.total = total;
  }

  more(): boolean {
    return this.sent < this.total;
  }

  send(index: number): Promise<HandedChunk | null> {
    this.sent++;
    this.onSend(index);
    const chunk: HandedChunk = { written: Promise.resolve() };
    return Promise.resolve(chunk);
  }
}

function settle(): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(resolve, 0); });
}

export default function linkWorkTest() {
  describe('LinkWork', () => {
    it('theOrderRuleCoversSingleItemsOnLinksWhereBothSidesNamedTheCap', 0, () => {
      const cap: string[] = [BLE_STANDBY_CAP];
      expect(orderRuleCovers(cap, cap, undefined)).assertTrue();
      expect(orderRuleCovers(cap, cap, null)).assertTrue();
      // The peer did not name it, or this side did not: applied as before.
      expect(orderRuleCovers(cap, ['file-ack'], undefined)).assertFalse();
      expect(orderRuleCovers([], cap, undefined)).assertFalse();
      // A batch's members keep their group rules.
      const batch: EntryBatch = { Id: 'b1', Index: 0, Count: 2 };
      expect(orderRuleCovers(cap, cap, batch)).assertFalse();
    });

    it('aStreamOnOneLinkDoesNotBlockTheSameFileOnAnother', 0, () => {
      const streams: OutgoingStreams<string> = new OutgoingStreams<string>();
      const onBle: OutgoingStream | null = streams.begin('ble', 'ABCD', null);
      expect(onBle !== null).assertTrue();
      // Asked again over the same link, in another spelling: still one stream.
      expect(streams.begin('ble', 'abcd', null)).assertNull();
      // Asked over IP while the BLE stream winds down: a stream of its own.
      expect(streams.begin('ip', 'abcd', null) !== null).assertTrue();
      expect(streams.streaming('ble', 'abcd')).assertTrue();
      expect(streams.streaming('ip', 'ABCD')).assertTrue();
    });

    it('anAckCountsOnlyForTheStreamOnItsOwnLink', 0, () => {
      const streams: OutgoingStreams<string> = new OutgoingStreams<string>();
      const ble: AckWindow = new AckWindow(4, 1000, new StillTimers());
      const ip: AckWindow = new AckWindow(4, 1000, new StillTimers());
      streams.begin('ble', 'f', ble);
      streams.begin('ip', 'f', ip);
      ip.sent(0);
      ip.sent(1);
      ble.sent(0);
      ble.sent(1);
      streams.ack('ip', 'F', 1);
      expect(ip.unacked).assertEqual(0);
      expect(ble.unacked).assertEqual(2);
      streams.ack('other', 'f', 1);
      expect(ble.unacked).assertEqual(2);
    });

    it('cuttingALinkStopsItsStreamsAndLetsTheFileStartAgain', 0, () => {
      const streams: OutgoingStreams<string> = new OutgoingStreams<string>();
      const acks: AckWindow = new AckWindow(4, 1000, new StillTimers());
      const onBle: OutgoingStream = streams.begin('ble', 'f', acks) as OutgoingStream;
      const onIp: OutgoingStream = streams.begin('ip', 'f', null) as OutgoingStream;
      streams.cut('ble');
      expect(onBle.cut).assertTrue();
      expect(acks.hasRoom).assertFalse();
      expect(onIp.cut).assertFalse();
      expect(streams.streaming('ble', 'f')).assertFalse();
      // The old stream ending later leaves a new one on that link alone.
      const again: OutgoingStream = streams.begin('ble', 'f', null) as OutgoingStream;
      streams.end('ble', 'f', onBle);
      expect(streams.streaming('ble', 'f')).assertTrue();
      streams.end('ble', 'f', again);
      expect(streams.streaming('ble', 'f')).assertFalse();
    });

    it('aCutStreamToAReceiverThatDoesNotAckStopsAtTheNextChunk', 0, async () => {
      const streams: OutgoingStreams<string> = new OutgoingStreams<string>();
      const stream: OutgoingStream = streams.begin('ble', 'f', null) as OutgoingStream;
      const inner: CountingSender = new CountingSender(100);
      inner.onSend = (index: number) => { if (index === 4) streams.cut('ble'); };
      const end: PumpEnd = await pumpChunks(new CuttableSender(inner, stream), null, 8);
      expect(end).assertEqual('ended');
      expect(inner.sent).assertEqual(5);
    });

    it('aCutStreamWaitingForAnAckEndsAtOnce', 0, async () => {
      const streams: OutgoingStreams<string> = new OutgoingStreams<string>();
      const acks: AckWindow = new AckWindow(4, 30000, new StillTimers());
      const stream: OutgoingStream = streams.begin('ble', 'f', acks) as OutgoingStream;
      const inner: CountingSender = new CountingSender(100);
      const done: Promise<PumpEnd> = pumpChunks(new CuttableSender(inner, stream), acks, 8);
      await settle();
      expect(inner.sent).assertEqual(4);
      streams.cut('ble');
      expect(await done).assertEqual('ended');
      expect(inner.sent).assertEqual(4);
    });
  });
}
