// When the BLE fallback may run: the Me switch on, ACCESS_BLUETOOTH held
// and the page in view. Each change starts or stops the controller to match.

export interface Startable {
  start(): void;
  stop(): void;
}

export class BleGate {
  private wanted: boolean = true;
  private granted: boolean = false;
  private visible: boolean = false;
  private target: Startable | null = null;

  get mayRun(): boolean {
    return this.wanted && this.granted && this.visible;
  }

  // What the Me switch shows.
  get switchedOn(): boolean {
    return this.wanted && this.granted;
  }

  attach(target: Startable): void {
    this.target = target;
    this.apply();
  }

  // Both at once, so a change of both starts or stops it once.
  setChoice(wanted: boolean, granted: boolean): void {
    this.wanted = wanted;
    this.granted = granted;
    this.apply();
  }

  setWanted(value: boolean): void {
    this.wanted = value;
    this.apply();
  }

  setGranted(value: boolean): void {
    this.granted = value;
    this.apply();
  }

  setVisible(value: boolean): void {
    this.visible = value;
    this.apply();
  }

  private apply(): void {
    if (this.target === null) return;
    if (this.mayRun) {
      this.target.start();
    } else {
      this.target.stop();
    }
  }
}
