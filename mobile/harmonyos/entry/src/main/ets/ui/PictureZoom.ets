// Pinch-zoom and pan for the item preview's picture, apart from the UI.
//
// The picture is drawn scaled about its own centre, then translated in screen
// vp. Points are in vp from the top-left of the area the gestures sit on (the
// same space as PinchGesture's pinchCenterX/Y), and the picture's frame in
// that space comes from setFrame.
//
// While fingers are down the picture stays under them, even past the zoom
// limits, where it stretches with growing resistance (like an overscrolled
// list). Only once the last finger lifts does it go back within limits:
// settle gives where it should end up, and springAt the curve to get there.

export interface ZoomView {
  scale: number;
  x: number;
  y: number;
}

export const MIN_ZOOM: number = 1;
export const MAX_ZOOM: number = 4;
// How far past each limit a pinch can stretch at most, in log scale: past 4x
// it tops out near 4 * e^0.35 (5.7x), under 1x near e^-0.5 (0.6x).
const OVER_STRETCH: number = 0.35;
const UNDER_STRETCH: number = 0.5;
// The spring back: its response (s) and damping ratio, the same feel as the
// app's springMotion(0.38, 0.86), and how long until it is at rest.
const SPRING_RESPONSE_S: number = 0.38;
const SPRING_DAMPING: number = 0.86;
export const SPRING_MS: number = 600;

export function restingZoom(): ZoomView {
  return { scale: MIN_ZOOM, x: 0, y: 0 };
}

export function sameZoom(a: ZoomView, b: ZoomView): boolean {
  return Math.abs(a.scale - b.scale) < 0.001 && Math.abs(a.x - b.x) < 0.5 && Math.abs(a.y - b.y) < 0.5;
}

export function lerpZoom(a: ZoomView, b: ZoomView, p: number): ZoomView {
  return { scale: a.scale + (b.scale - a.scale) * p, x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p };
}

// The spring's progress (0 to about 1, overshooting a little) t seconds in.
// Run frame by frame (not with animateTo), so the on-screen picture is always
// the stored one and a finger that grabs it mid-spring picks it up there.
export function springAt(t: number): number {
  const w0: number = 2 * Math.PI / SPRING_RESPONSE_S;
  const decay: number = SPRING_DAMPING * w0;
  const wd: number = w0 * Math.sqrt(1 - SPRING_DAMPING * SPRING_DAMPING);
  return 1 - Math.exp(-decay * t) * (Math.cos(wd * t) + decay / wd * Math.sin(wd * t));
}

// Rubber band: d past the limit becomes less and less, never over c.
function rubber(d: number, c: number): number {
  return c * d / (d + c);
}

function stretchScale(raw: number): number {
  if (raw > MAX_ZOOM) return MAX_ZOOM * Math.exp(rubber(Math.log(raw / MAX_ZOOM), OVER_STRETCH));
  if (raw < MIN_ZOOM) return MIN_ZOOM * Math.exp(-rubber(Math.log(MIN_ZOOM / raw), UNDER_STRETCH));
  return raw;
}

// The other way: the pinch scale that stretches to s. A pinch that starts on a
// stretched picture (caught mid-spring) begins from this, so it doesn't stretch
// twice and jump. The band never reaches its cap, so u stays under c.
function unstretchScale(s: number): number {
  if (s > MAX_ZOOM) {
    const u: number = Math.min(Math.log(s / MAX_ZOOM), OVER_STRETCH * 0.999);
    return MAX_ZOOM * Math.exp(OVER_STRETCH * u / (OVER_STRETCH - u));
  }
  if (s < MIN_ZOOM) {
    const u: number = Math.min(Math.log(MIN_ZOOM / s), UNDER_STRETCH * 0.999);
    return MIN_ZOOM * Math.exp(-UNDER_STRETCH * u / (UNDER_STRETCH - u));
  }
  return s;
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.min(hi, Math.max(lo, v));
}

export class PictureZoom {
  // The drawn picture's unscaled frame: its centre and size.
  private centreX: number = 0;
  private centreY: number = 0;
  private width: number = 0;
  private height: number = 0;
  // The pinch: the scale it began at, the gesture's own scale then (already a
  // little past 1 by the time it is recognised), and the point of the picture
  // under the fingers then, in unscaled vp from the picture's centre. Keeping
  // that point under the fingers anchors the zoom there and lets a two-finger
  // drift move the picture too.
  private pinchScale: number = 1;
  private pinchGestureScale: number = 1;
  private anchorX: number = 0;
  private anchorY: number = 0;
  // Where the fingers last were in a pinch, from the picture's centre: the
  // spring back from over-zoom shrinks about it. Zero (the centre) otherwise.
  private focusX: number = 0;
  private focusY: number = 0;
  // The pan: where the picture was when it began, and its latest offset.
  private panBaseX: number = 0;
  private panBaseY: number = 0;
  private panX: number = 0;
  private panY: number = 0;
  private pinching: boolean = false;

  // The Image's box, and the picture's width / height: ImageFit.Contain draws
  // the picture centred in the box, so its frame is the fitted part.
  setFrame(x: number, y: number, w: number, h: number, ratio: number): void {
    this.centreX = x + w / 2;
    this.centreY = y + h / 2;
    if (ratio > 0 && h > 0 && w / h > ratio) {
      this.width = h * ratio;
      this.height = h;
    } else {
      this.width = w;
      this.height = ratio > 0 ? w / ratio : h;
    }
  }

  // The first finger is down: a new touch.
  begin(): void {
    this.pinching = false;
    this.focusX = 0;
    this.focusY = 0;
  }

  pinchStart(view: ZoomView, gestureScale: number, fx: number, fy: number): void {
    this.pinching = true;
    this.pinchScale = unstretchScale(view.scale);
    this.pinchGestureScale = gestureScale > 0 ? gestureScale : 1;
    this.anchorX = (fx - this.centreX - view.x) / view.scale;
    this.anchorY = (fy - this.centreY - view.y) / view.scale;
  }

  // Null when the fingers are so close the gesture's scale is 0 (or not a
  // number): the picture stays where it is rather than turning NaN, which
  // draws as 1x and looks like a snap back.
  pinchUpdate(gestureScale: number, fx: number, fy: number): ZoomView | null {
    if (!(gestureScale > 0) || !Number.isFinite(gestureScale)) return null;
    const s: number = stretchScale(this.pinchScale * gestureScale / this.pinchGestureScale);
    this.focusX = fx - this.centreX;
    this.focusY = fy - this.centreY;
    return { scale: s, x: this.focusX - s * this.anchorX, y: this.focusY - s * this.anchorY };
  }

  // A finger still down pans on from where the picture is now, not from
  // where that pan began.
  pinchEnd(view: ZoomView): void {
    this.pinching = false;
    this.panBaseX = view.x - this.panX;
    this.panBaseY = view.y - this.panY;
  }

  panStart(view: ZoomView): void {
    this.panBaseX = view.x;
    this.panBaseY = view.y;
    this.panX = 0;
    this.panY = 0;
  }

  // Null while a pinch drives the picture, or at 1x and under, where one
  // finger has nothing to move.
  panUpdate(view: ZoomView, dx: number, dy: number): ZoomView | null {
    this.panX = dx;
    this.panY = dy;
    if (this.pinching || view.scale <= MIN_ZOOM) return null;
    return { scale: view.scale, x: this.panBaseX + dx, y: this.panBaseY + dy };
  }

  // Where the picture goes once the last finger lifts: back within the zoom
  // limits, shrinking or growing about where the fingers were, and no further
  // off centre than keeps its edges outside its own unscaled frame - so at 1x,
  // back in place.
  settle(view: ZoomView): ZoomView {
    const s: number = clamp(view.scale, MIN_ZOOM, MAX_ZOOM);
    const k: number = s / view.scale;
    const x: number = this.focusX + (view.x - this.focusX) * k;
    const y: number = this.focusY + (view.y - this.focusY) * k;
    const maxX: number = (s - MIN_ZOOM) * this.width / 2;
    const maxY: number = (s - MIN_ZOOM) * this.height / 2;
    return { scale: s, x: clamp(x, -maxX, maxX), y: clamp(y, -maxY, maxY) };
  }
}
