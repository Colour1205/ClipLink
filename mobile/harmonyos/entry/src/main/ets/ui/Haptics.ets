import { vibrator } from '@kit.SensorServiceKit';

// The tick under an ordinary tap. bindContextMenu's own hapticFeedbackMode
// already gives the long-press menu one, but clickEffect is a visual bounce
// only (no haptic at all, per Huawei's ArkUI reference), so a Button/onClick
// gets its vibration from @ohos.vibrator directly. 'haptic.effect.sharp', not
// 'soft': soft is the looser, lower-frequency preset that read as a short
// buzz; sharp is the crisp tick that matches the menu's. Fire-and-forget: a
// missing or unsupported vibrator must never block or throw out of a click
// handler over something this cosmetic.
export function tapHaptic(): void {
  vibrator.startVibration({ type: 'preset', effectId: 'haptic.effect.sharp', count: 1 }, { usage: 'touch' })
    .catch(() => { /* no haptic hardware, or effect unsupported - fine to just skip it */ });
}
