// What to do with whoever answered a dial made here.
//
// expected is who the dial was for: a trusted device's id when this device
// dialled on its own (the off-LAN redial, a beacon's dial, auto-connect), or
// null when the user started it (pair by address, a QR or pairing link),
// which is for whoever answers. An automatic dial answered by anyone else -
// say a new device that DHCP gave the old address to - is dropped quietly:
// it never becomes a pairing request this device seemed to make.
import { sameIdentityKey } from './PeerConnection';

export type DialAnswer = 'keep' | 'drop';

export function dialAnswer(expected: string | null, answered: string): DialAnswer {
  if (expected === null) return 'keep';
  return sameIdentityKey(expected, answered) ? 'keep' : 'drop';
}
