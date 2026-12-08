// Who gets a beacon sent straight back, and when.
//
// Broadcast reaches some devices one way only: a Wi-Fi access point or a
// phone in power save can drop the broadcasts one side sends while the other
// side's get through. So a device that hears a beacon answers its sender with
// its own beacon by unicast, which those filters leave alone; then hearing in
// one direction is enough for both to see each other. At most once per
// sender per REPLY_GAP_MS, so two devices answering each other cost one
// datagram each way per gap.

export const REPLY_GAP_MS: number = 10_000;
// Senders remembered before the list starts over.
const MAX_SENDERS: number = 64;

export class BeaconReplies {
  private lastReply: Map<string, number> = new Map<string, number>();

  // Whether to answer the beacon from senderIp now; true also counts as
  // answering it.
  shouldReply(senderIp: string, nowMs: number): boolean {
    if (senderIp.length === 0) return false;
    const last: number | undefined = this.lastReply.get(senderIp);
    if (last !== undefined && nowMs - last < REPLY_GAP_MS) return false;
    if (last === undefined && this.lastReply.size >= MAX_SENDERS) this.lastReply.clear();
    this.lastReply.set(senderIp, nowMs);
    return true;
  }

  clear(): void {
    this.lastReply.clear();
  }
}
