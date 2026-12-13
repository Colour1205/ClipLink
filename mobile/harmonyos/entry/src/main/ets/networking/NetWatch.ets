// Watches the default network (docs/ble-v2-plan.md §3.4, trigger 1): when it
// goes, the IP links that ran over it are closed at once rather than when
// their heartbeat notices, so a standby takes over in about no time. The
// local addresses of each network are noted while it is up, as a lost one
// can no longer be asked. When one comes up, the reconnect pass runs now.

import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface NetWatchHooks {
  // A network went. addresses: this device's addresses on it, or null when
  // they are not known.
  lost: (addresses: string[] | null) => void;
  available: () => void;
  log: (message: string) => void;
}

function addressesOf(net: connection.NetHandle): string[] | null {
  try {
    return connection.getConnectionPropertiesSync(net).linkAddresses.map((l: connection.LinkAddress) => l.address.address);
  } catch (e) {
    return null;
  }
}

export class NetWatch {
  private hooks: NetWatchHooks;
  private watcher: connection.NetConnection | null = null;
  private addresses: Map<number, string[]> = new Map<number, string[]>();

  constructor(hooks: NetWatchHooks) {
    this.hooks = hooks;
  }

  start(): void {
    if (this.watcher !== null) return;
    try {
      const watcher: connection.NetConnection = connection.createNetConnection();
      watcher.on('netAvailable', (net: connection.NetHandle) => {
        this.note(net, addressesOf(net));
        this.hooks.available();
      });
      watcher.on('netConnectionPropertiesChange', (change: connection.NetConnectionPropertyInfo) => {
        this.note(change.netHandle, change.connectionProperties.linkAddresses
          .map((l: connection.LinkAddress) => l.address.address));
      });
      watcher.on('netLost', (net: connection.NetHandle) => { this.gone(net.netId); });
      watcher.register((e: BusinessError) => {
        if (e) this.hooks.log(`net watch: register failed ${e.code}`);
      });
      this.watcher = watcher;
    } catch (e) {
      this.hooks.log(`net watch: unavailable (${(e as BusinessError)?.code ?? e})`);
    }
  }

  stop(): void {
    const watcher: connection.NetConnection | null = this.watcher;
    this.watcher = null;
    this.addresses.clear();
    if (watcher === null) return;
    try {
      watcher.unregister(() => {});
    } catch (e) {
      // never registered
    }
  }

  private note(net: connection.NetHandle, found: string[] | null): void {
    if (found !== null) this.addresses.set(net.netId, found);
  }

  private gone(netId: number): void {
    const addresses: string[] | null = this.addresses.get(netId) ?? null;
    this.addresses.delete(netId);
    this.hooks.log(`net watch: network ${netId} lost (${addresses === null ? 'addresses unknown' : `${addresses.length} address(es)`})`);
    this.hooks.lost(addresses);
  }
}
