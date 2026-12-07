import { curves } from '@kit.ArkUI';

// Small things that change on a tap: the selected device chip, the selected
// sidebar row. A springMotion, so a second tap mid-way takes the motion over
// at the speed it had instead of restarting it from rest.
export const SPRING_QUICK: ICurve = curves.springMotion(0.26, 0.8);

// A spring for a change; with reduce motion it jumps.
export function spring(reduceMotion: boolean, curve: ICurve = SPRING_QUICK): AnimateParam {
  return reduceMotion ? { duration: 0 } : { curve: curve };
}

// The AppStorage keys the page publishes for its components (which cannot
// read its own state): whether the device renders the system material, and
// the system's reduce-animations setting.
export const MATERIAL_KEY: string = 'cl.material';
export const REDUCE_MOTION_KEY: string = 'cl.reduceMotion';
