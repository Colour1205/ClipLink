import abilityTest from './Ability.test';
import pbkdf2DeviceTest from './Pbkdf2Device.test';

export default function testsuite() {
  abilityTest();
  pbkdf2DeviceTest();
}
