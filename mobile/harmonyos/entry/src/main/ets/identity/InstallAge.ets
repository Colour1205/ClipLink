// Whether this start is the first one of a fresh install, or one after an
// upgrade, for settings whose default changed (see
// DeviceSettings.settleNotifyReceivedSync). Decided before anything of this
// run is written: every build since 2.0 stores settings, the history or the
// trust list as soon as it is used, so any of them being there means an
// older build ran here first.

export interface InstallTraces {
  // The keys already stored in the device settings.
  settingsKeys: string[];
  // The history file is there.
  hasHistory: boolean;
  // The trust list's preferences file is there.
  hasTrustStore: boolean;
}

export function isExistingInstall(traces: InstallTraces): boolean {
  return traces.settingsKeys.length > 0 || traces.hasHistory || traces.hasTrustStore;
}

// New-item notifications at the first start of a build that defaults them
// off: older builds had them on and stored the switch only when it was
// flipped, so an upgrade keeps them on and a fresh install starts off.
export function notifyReceivedAtFirstRun(traces: InstallTraces): boolean {
  return isExistingInstall(traces);
}
