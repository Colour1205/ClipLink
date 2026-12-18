import { describe, it, expect } from '@ohos/hypium';
import {
  AT_REST, Deform, PRESS_SCALE, nearestSegment, pressDeform, thumbStretch, thumbUnderFinger
} from '../main/ets/ui/GlassTouch';

// How a glass pill answers a finger: grows, squashes and stretches, and how a
// switch's thumb follows and settles.
export default function glassTouchTest() {
  describe('GlassTouch', () => {
    it('growsEvenlyOnAPressThatHasNotMoved', 0, () => {
      const d: Deform = pressDeform(0, 0, true);
      expect(d.scaleX).assertEqual(PRESS_SCALE);
      expect(d.scaleY).assertEqual(PRESS_SCALE);
      expect(d.x).assertEqual(0);
      expect(d.y).assertEqual(0);
    });

    it('stretchesAlongASidewaysDragAndNarrowsAcross', 0, () => {
      const d: Deform = pressDeform(40, 5, true);
      expect(d.scaleX > PRESS_SCALE).assertTrue();
      expect(d.scaleY < PRESS_SCALE).assertTrue();
      expect(d.x > 0).assertTrue();
    });

    it('stretchesAlongAnUpwardDrag', 0, () => {
      const d: Deform = pressDeform(3, -50, true);
      expect(d.scaleY > PRESS_SCALE).assertTrue();
      expect(d.scaleX < PRESS_SCALE).assertTrue();
      expect(d.y < 0).assertTrue();
    });

    it('capsTheStretchAndThePull', 0, () => {
      const far: Deform = pressDeform(5000, 0, true);
      const farther: Deform = pressDeform(9000, 0, true);
      expect(far.scaleX).assertEqual(farther.scaleX);
      expect(far.x).assertEqual(8);
      expect(pressDeform(-5000, 0, true).x).assertEqual(-8);
    });

    it('onlyGrowsWhenStretchIsOff', 0, () => {
      const d: Deform = pressDeform(60, 0, false);
      expect(d.scaleX).assertEqual(PRESS_SCALE);
      expect(d.scaleY).assertEqual(PRESS_SCALE);
      expect(d.x).assertEqual(0);
    });

    it('restsAtOne', 0, () => {
      expect(AT_REST.scaleX).assertEqual(1);
      expect(AT_REST.scaleY).assertEqual(1);
    });

    it('stretchesAThumbWithSpeedEitherWay', 0, () => {
      expect(thumbStretch(0).scaleX).assertEqual(1);
      expect(thumbStretch(800).scaleX > 1).assertTrue();
      expect(thumbStretch(-800).scaleX).assertEqual(thumbStretch(800).scaleX);
      expect(thumbStretch(800).scaleY < 1).assertTrue();
      expect(thumbStretch(99999).scaleX).assertEqual(thumbStretch(1600).scaleX);
    });

    it('centresTheThumbUnderTheFingerWithinItsEnds', 0, () => {
      expect(thumbUnderFinger(150, 144, 4, 148)).assertEqual(78);
      expect(thumbUnderFinger(0, 144, 4, 148)).assertEqual(4);
      expect(thumbUnderFinger(400, 144, 4, 148)).assertEqual(148);
    });

    it('settlesOnTheSegmentTheThumbIsOver', 0, () => {
      expect(nearestSegment(4, 4, 144, 2)).assertEqual(0);
      expect(nearestSegment(75, 4, 144, 2)).assertEqual(0);
      expect(nearestSegment(77, 4, 144, 2)).assertEqual(1);
      expect(nearestSegment(148, 4, 144, 2)).assertEqual(1);
      expect(nearestSegment(900, 4, 144, 2)).assertEqual(1);
      expect(nearestSegment(-900, 4, 144, 2)).assertEqual(0);
    });
  });
}
