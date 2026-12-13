// One GATT operation at a time per radio role (docs/ble-fallback-design.md
// §4: "one serial op queue, retry on 2900011"). HarmonyOS refuses an
// operation while the last is still going with 2900011 "busy"; that one is
// tried again after a short pause, anything else fails the operation.

import { BusinessError } from '@kit.BasicServicesKit';

export const BUSY_CODE: number = 2900011;
export const BUSY_RETRY_MS: number = 10;
export const BUSY_TRIES: number = 50;

export type GattOp = () => Promise<void>;

function codeOf(e: BusinessError): number {
  return typeof e?.code === 'number' ? e.code : -1;
}

function pause(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => { setTimeout(resolve, ms); });
}

export class GattOpQueue {
  private chain: Promise<void> = Promise.resolve();
  private retryMs: number;

  constructor(retryMs: number = BUSY_RETRY_MS) {
    this.retryMs = retryMs;
  }

  run(op: GattOp): Promise<void> {
    const current: Promise<void> = this.chain.then(() => this.withRetry(op));
    this.chain = current.catch(() => {});
    return current;
  }

  private async withRetry(op: GattOp): Promise<void> {
    for (let tries = 1; ; tries++) {
      try {
        await op();
        return;
      } catch (e) {
        if (codeOf(e as BusinessError) !== BUSY_CODE || tries >= BUSY_TRIES) throw e as Error;
        await pause(this.retryMs);
      }
    }
  }
}
