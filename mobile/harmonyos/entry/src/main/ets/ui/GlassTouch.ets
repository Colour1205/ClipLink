// The numbers behind a glass pill's answer to a finger: how far it grows on a
// press, how it squashes and stretches as the finger drags, and how a sliding
// thumb stretches with speed. Plain functions, so they are unit tested.

// How much a pressed pill grows.
export const PRESS_SCALE: number = 1.04;
// How far a drag pulls the pill along (a fraction of the finger's travel), and
// the most it moves in vp.
const PULL: number = 0.12;
const MAX_PULL_VP: number = 8;
// Finger travel in vp at which the stretch is full, and how much the pill
// stretches along the drag then (it narrows across by half as much).
const FULL_STRETCH_VP: number = 80;
const MAX_STRETCH: number = 0.05;
// Speed in vp/s at which a sliding thumb is stretched the most, and by how much.
const FULL_SPEED_VP_S: number = 1600;
const MAX_THUMB_STRETCH: number = 0.22;

export class Deform {
  readonly scaleX: number;
  readonly scaleY: number;
  readonly x: number;
  readonly y: number;

  constructor(scaleX: number, scaleY: number, x: number, y: number) {
    this.scaleX = scaleX;
    this.scaleY = scaleY;
    this.x = x;
    this.y = y;
  }
}

export const AT_REST: Deform = new Deform(1, 1, 0, 0);

function clamp(value: number, low: number, high: number): number {
  return Math.min(high, Math.max(low, value));
}

// A pill pressed with the finger `dx`, `dy` vp from where it went down. With
// `stretch` off it only grows (a pill whose drag moves something inside it).
export function pressDeform(dx: number, dy: number, stretch: boolean): Deform {
  if (!stretch) return new Deform(PRESS_SCALE, PRESS_SCALE, 0, 0);
  const alongX: boolean = Math.abs(dx) >= Math.abs(dy);
  const travel: number = Math.min(1, Math.max(Math.abs(dx), Math.abs(dy)) / FULL_STRETCH_VP);
  const along: number = PRESS_SCALE + travel * MAX_STRETCH;
  const across: number = PRESS_SCALE - travel * MAX_STRETCH / 2;
  return new Deform(
    alongX ? along : across,
    alongX ? across : along,
    clamp(dx * PULL, -MAX_PULL_VP, MAX_PULL_VP),
    clamp(dy * PULL, -MAX_PULL_VP, MAX_PULL_VP)
  );
}

// A thumb sliding sideways at `velocity` vp/s: longer along the slide, a
// little thinner across it.
export function thumbStretch(velocity: number): Deform {
  const amount: number = Math.min(1, Math.abs(velocity) / FULL_SPEED_VP_S) * MAX_THUMB_STRETCH;
  return new Deform(1 + amount, 1 - amount * 0.4, 0, 0);
}

// Where a thumb `width` wide goes so its middle sits under the finger at `x`,
// kept between `first` and `last` (its resting places at the two ends).
export function thumbUnderFinger(x: number, width: number, first: number, last: number): number {
  return clamp(x - width / 2, first, last);
}

// The segment a thumb at `left` settles on: the one its middle is over.
export function nearestSegment(left: number, first: number, segmentWidth: number, count: number): number {
  const index: number = Math.round((left - first) / segmentWidth);
  return clamp(index, 0, count - 1);
}
