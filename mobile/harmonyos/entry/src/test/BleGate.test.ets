import { describe, it, expect } from '@ohos/hypium';
import { BleGate, Startable } from '../main/ets/ble/BleGate';

// Counts calls, and whether the last one was a start.
class FakeController implements Startable {
  starts: number = 0;
  stops: number = 0;
  running: boolean = false;

  start(): void {
    this.starts++;
    this.running = true;
  }

  stop(): void {
    this.stops++;
    this.running = false;
  }
}

export default function bleGateTest() {
  describe('BleGate', () => {
    it('runs only with the switch on, the permission held and the page in view', 0, () => {
      const gate: BleGate = new BleGate();
      const controller: FakeController = new FakeController();
      gate.attach(controller);
      expect(controller.running).assertFalse();
      gate.setVisible(true);
      expect(controller.running).assertFalse();
      gate.setGranted(true);
      expect(controller.running).assertTrue();
      gate.setWanted(false);
      expect(controller.running).assertFalse();
      gate.setWanted(true);
      expect(controller.running).assertTrue();
      gate.setVisible(false);
      expect(controller.running).assertFalse();
    });

    it('the switch shows on only with the permission held', 0, () => {
      const gate: BleGate = new BleGate();
      expect(gate.switchedOn).assertFalse();
      gate.setGranted(true);
      expect(gate.switchedOn).assertTrue();
      gate.setWanted(false);
      expect(gate.switchedOn).assertFalse();
    });

    it('a permission taken away in Settings stops it without a start first', 0, () => {
      const gate: BleGate = new BleGate();
      const controller: FakeController = new FakeController();
      gate.setChoice(true, true);
      gate.setVisible(true);
      gate.attach(controller);
      expect(controller.starts).assertEqual(1);
      gate.setChoice(true, false);
      expect(controller.starts).assertEqual(1);
      expect(controller.running).assertFalse();
    });

    it('does nothing before a controller is attached', 0, () => {
      const gate: BleGate = new BleGate();
      gate.setChoice(true, true);
      gate.setVisible(true);
      expect(gate.mayRun).assertTrue();
      const controller: FakeController = new FakeController();
      gate.attach(controller);
      expect(controller.running).assertTrue();
    });
  });
}
