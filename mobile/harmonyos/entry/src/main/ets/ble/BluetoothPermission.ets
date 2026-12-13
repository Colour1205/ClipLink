// ohos.permission.ACCESS_BLUETOOTH: the BLE fallback's advert, GATT server,
// scan and dials (docs/ble-fallback-design.md §6). A user_grant permission,
// declared for EntryAbility with usedScene "inuse" (module.json5): the
// fallback runs in the foreground only. The user can refuse it, or take it
// away in Settings, so the fallback starts only while it is held.

import { abilityAccessCtrl, bundleManager, common, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const ACCESS_BLUETOOTH: Permissions = 'ohos.permission.ACCESS_BLUETOOTH';
const LOG_DOMAIN = 0x0001;
const LOG_TAG = 'ClipLinkNet';

function plog(message: string): void {
  hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', `bluetooth permission: ${message}`);
}

// Whether the app holds it now.
export function isBluetoothGranted(): boolean {
  try {
    const info: bundleManager.BundleInfo =
      bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    const status: abilityAccessCtrl.GrantStatus =
      abilityAccessCtrl.createAtManager().checkAccessTokenSync(info.appInfo.accessTokenId, ACCESS_BLUETOOTH);
    return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (e) {
    const be = e as BusinessError;
    plog(`check failed ${be.code} ${be.message}`);
    return false;
  }
}

// Asks for it (the system's own prompt, worded with the reason in
// module.json5). True if it is held afterwards.
export async function requestBluetooth(context: common.UIAbilityContext): Promise<boolean> {
  try {
    const result: PermissionRequestResult =
      await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, [ACCESS_BLUETOOTH]);
    plog(`request -> authResults=${JSON.stringify(result.authResults)}`);
    return result.authResults.length > 0 && result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (e) {
    const be = e as BusinessError;
    plog(`request failed ${be.code} ${be.message}`);
    return false;
  }
}
