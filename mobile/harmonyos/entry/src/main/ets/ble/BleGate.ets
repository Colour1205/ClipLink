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
  private log: (message: string) => void;
  private lastLogged: string = '';

  constructor(log: (message: string) => void = (message: string) => {}) {
    this.log = log;
  }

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
    const verdict: string = this.target === null ? 'waiting for keys' : (this.mayRun ? 'run' : 'stop');
    const line: string = `ble gate: wanted=${this.wanted} granted=${this.granted} visible=${this.visible} -> ${verdict}`;
    if (line !== this.lastLogged) {
      this.lastLogged = line;
      this.log(line);
    }
    if (this.target === null) return;
    if (this.mayRun) {
      this.target.start();
    } else {
      this.target.stop();
    }
  }
}
