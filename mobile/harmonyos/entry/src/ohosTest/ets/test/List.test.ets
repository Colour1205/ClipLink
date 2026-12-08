import abilityTest from './Ability.test';
import pbkdf2DeviceTest from './Pbkdf2Device.test';
import pluralsDeviceTest from './PluralsDevice.test';

export default function testsuite() {
  abilityTest();
  pbkdf2DeviceTest();
  pluralsDeviceTest();
}
