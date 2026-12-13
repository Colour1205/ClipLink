import { describe, it, expect } from '@ohos/hypium';
import { Segment, SegmentWriter, closePacket, decodeSegment, payloadMax } from '../main/ets/ble/SegmentCodec';
import { ReorderBuffer, StreamClose } from '../main/ets/ble/ReorderBuffer';
import {
  CloseVector, DecodeVector, EncodeVector, ReorderStep, ReorderVector, SegmentVectors, VECTORS, fromHex, joinHex, toHex
} from './BleVectors';

const S: SegmentVectors = VECTORS.segments;

function closeText(close: StreamClose | null): string {
  return close === null ? 'open' : `${close.by}:${close.reason}`;
}

// Runs one reorder case as docs/ble-wire.md §9 says: the gap timer is checked
// at each step's time before the packet, and at tick_ms when given.
function runReorder(c: ReorderVector): string {
  const buffer: ReorderBuffer = new ReorderBuffer(c.next);
  const delivered: Uint8Array[] = [];
  c.steps.forEach((step: ReorderStep) => {
    buffer.push(fromHex(step.packet), step.t_ms);
    buffer.take().forEach((part: Uint8Array) => delivered.push(part));
  });
  if (c.tick_ms !== null) buffer.tick(c.tick_ms);
  buffer.take().forEach((part: Uint8Array) => delivered.push(part));
  return `${joinHex(delivered)}|${buffer.next}|${closeText(buffer.close)}`;
}

// The segment layer against docs/ble-vectors.json.
export default function bleSegmentsTest() {
  describe('BleSegments', () => {
    it('payloadMaxMatches', 0, () => {
      Object.keys(S.segment_payload_max).forEach((v: string) => {
        expect(payloadMax(Number(v))).assertEqual(S.segment_payload_max[v]);
      });
    });

    it('encodeMatches', 0, () => {
      S.encode.forEach((c: EncodeVector) => {
        const writer: SegmentWriter = new SegmentWriter(c.first_seq);
        const packets: string[] = writer.packets(fromHex(c.data), c.v).map((p: Uint8Array) => toHex(p));
        expect(`${c.name}:${packets.join(',')}`).assertEqual(`${c.name}:${c.packets.join(',')}`);
        expect(writer.nextSeq).assertEqual(c.next_seq);
      });
    });

    it('vMayChangeBetweenPackets', 0, () => {
      const writer: SegmentWriter = new SegmentWriter();
      const data: Uint8Array = fromHex('000102030405');
      const first: Uint8Array = writer.next(data, 0, 3);
      const second: Uint8Array = writer.next(data, 2, 20);
      expect(toHex(first)).assertEqual('000001');
      expect(toHex(second)).assertEqual('0102030405');
    });

    it('closeMatches', 0, () => {
      Object.keys(S.close).forEach((reason: string) => {
        expect(toHex(closePacket(Number(reason)))).assertEqual(S.close[reason]);
      });
    });

    it('decodeMatches', 0, () => {
      S.decode.forEach((c: DecodeVector) => {
        const segment: Segment = decodeSegment(fromHex(c.packet));
        expect(`${c.packet}:${segment.kind}`).assertEqual(`${c.packet}:${c.kind}`);
        if (c.kind === 'data') {
          expect(segment.seq).assertEqual(c.seq as number);
          expect(toHex(segment.payload)).assertEqual(c.payload as string);
        } else if (c.kind === 'close') {
          expect(segment.reason).assertEqual(c.reason as number);
        }
      });
    });

    it('reorderMatches', 0, () => {
      S.reorder.forEach((c: ReorderVector) => {
        const close: CloseVector | null = c.expect.close;
        const wanted: string = `${c.expect.delivered}|${c.expect.next}|${close === null ? 'open' : `${close.by}:${close.reason}`}`;
        expect(`${c.name}=${runReorder(c)}`).assertEqual(`${c.name}=${wanted}`);
      });
    });

    it('anEmptyDataPacketIsBad', 0, () => {
      const buffer: ReorderBuffer = new ReorderBuffer();
      buffer.push(fromHex('00'), 0);
      expect(closeText(buffer.close)).assertEqual('self:5');
    });

    it('closesOverTheUnreadLimit', 0, () => {
      const buffer: ReorderBuffer = new ReorderBuffer(0, 4);
      buffer.push(fromHex('00414141'), 0);
      expect(buffer.close).assertNull();
      buffer.push(fromHex('024242'), 1); // parked: 3 + 2 unread
      expect(closeText(buffer.close)).assertEqual('self:3');
      // What was delivered stays readable.
      expect(joinHex(buffer.take())).assertEqual('414141');
    });

    it('takingFreesTheUnreadCount', 0, () => {
      const buffer: ReorderBuffer = new ReorderBuffer(0, 4);
      buffer.push(fromHex('00414141'), 0);
      buffer.take();
      buffer.push(fromHex('01424242'), 1);
      expect(buffer.close).assertNull();
      expect(buffer.unreadBytes).assertEqual(3);
    });

    it('bytesTheReaderHoldsCountAsUnread', 0, () => {
      let held: number = 0;
      const buffer: ReorderBuffer = new ReorderBuffer(0, 4, () => held);
      buffer.push(fromHex('00414141'), 0);
      held += buffer.take().length * 3;
      buffer.push(fromHex('014242'), 1); // 3 held by the reader + 2 delivered
      expect(closeText(buffer.close)).assertEqual('self:3');
    });
  });
}
