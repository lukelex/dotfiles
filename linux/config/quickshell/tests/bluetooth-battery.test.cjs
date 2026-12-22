const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const source = fs.readFileSync(path.join(__dirname, '../BluetoothService.qml'), 'utf8');
const Device = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../BluetoothDevice.js'), 'utf8'), Device);

test('power readings must belong to the exact device or its descendants', () => {
  const power = fs.readFileSync(path.join(__dirname, '../PowerService.qml'), 'utf8');
  const match = power.match(/  function bluetoothBatteries\([^]*?\n  \}/);
  const device = { ready: true, isPresent: true, nativePath: '/dev_A', model: 'Headphones', percentage: 0.9 };
  const values = [device, { ...device, nativePath: '/dev_A/left' }, { ...device, nativePath: '/dev_AB/left' },
    { ...device, isPresent: false }, { ...device, ready: false }];
  const read = vm.runInNewContext(`(${match[0]})`, {
    root: { batteryStateName: () => 'unknown' }, UPower: { devices: { values } },
  });
  assert.equal(read('/dev_A').map(part => part.path).join(), '/dev_A,/dev_A/left');
  assert.equal(read('').length, 0);
});

function setup() {
  const commands = [];
  const service = { _bluetoothBatteryWarnings: {}, bluetoothBatteryAlertsEnabled: true, bluetoothBatteryThreshold: 0.15 };
  service.batteries = device => Device.batteries(device, service.power, service.bluetoothBatteryThreshold);
  const match = source.match(/^( +)function checkBluetoothBattery\([^]*?\n\1\}/m);
  assert.ok(match);
  const check = vm.runInNewContext(`(${match[0].replace('): void', ')')})`, {
    service,
    Quickshell: { env: () => '/home/test', execDetached: command => commands.push(Array.from(command)) },
  });
  const device = { dbusPath: '/headphones', connected: true, batteryAvailable: true, battery: 0.15, name: 'Headphones' };
  return { check, commands, device, service };
}

test('resident Bluetooth battery alerts do not start notify-send', () => {
  const { check, commands, device, service } = setup();
  const notices = [];
  service.preferences = { backend: { postNotice(...args) { return notices.push(args); } } };
  check(device);
  check(device);
  assert.deepEqual(commands, []);
  assert.deepEqual(notices, [['bluetooth', 'Bluetooth battery low', 'Headphones has 15% battery remaining.']]);
});

test('already connected and newly connected low batteries notify once per connection', () => {
  const { check, commands, device } = setup();
  check(device);
  assert.equal(commands.length, 1);
  assert.equal(commands[0].at(-1), 'Headphones has 15% battery remaining.');
  assert.equal(commands[0][commands[0].indexOf('-u') + 1], 'critical');
  assert.ok(commands[0].some(arg => arg.endsWith('/battery-low.svg')));
  device.battery = 0.1;
  check(device);
  assert.equal(commands.length, 1);
  device.connected = false;
  check(device);
  device.connected = true;
  check(device);
  assert.equal(commands.length, 2);
});

test('crossing the threshold rearms after recovery and tracks each device independently', () => {
  const { check, commands, device } = setup();
  device.battery = 0.16;
  check(device);
  assert.equal(commands.length, 0);
  device.battery = 0.15;
  check(device);
  check({ ...device, dbusPath: '/mouse', name: 'Mouse', battery: 0 });
  assert.equal(commands.length, 2);
  device.battery = 0.5;
  check(device);
  device.battery = 0.05;
  check(device);
  assert.equal(commands.length, 3);
});

test('unavailable and invalid battery readings neither notify nor rearm', () => {
  const { check, commands, device } = setup();
  device.batteryAvailable = false;
  check(device);
  assert.equal(commands.length, 0);
  device.batteryAvailable = true;
  for (const battery of [NaN, Infinity, -1, 2]) {
    device.battery = battery;
    check(device);
  }
  assert.equal(commands.length, 0);
  device.battery = 0.1;
  check(device);
  device.batteryAvailable = false;
  check(device);
  device.batteryAvailable = true;
  check(device);
  assert.equal(commands.length, 1);
});

test('device names are passed as arguments with notification markup escaped', () => {
  const { check, commands, device } = setup();
  device.name = '<Mouse & Keyboard>';
  check(device);
  assert.equal(commands[0].at(-1), '&lt;Mouse &amp; Keyboard&gt; has 15% battery remaining.');
});

test('native watchers cover startup, connections, battery availability and charge updates', () => {
  assert.match(source, /_bluetoothBatteryWatchers: Instantiator \{\s+model: Bluetooth\.devices\s*\n/);
  assert.match(source, /readings: Device\.batteries\(modelData/);
  assert.match(source, /onReadingsChanged: service\.observe\(modelData/);
  assert.match(source, /Component\.onCompleted: service\.observe\(modelData/);
});

test('stale levels cannot alert; a change refreshes only the affected battery', () => {
  const { check, service, commands, device } = setup();
  const readings = [{ key: 'left', level: 0.1, low: true }, { key: 'right', level: 0.12, low: true }];
  let seen = Device.observeLevels(null, readings, 0);
  service.batteries = () => Device.withAge(readings, seen, 3600000);
  check(device);
  assert.equal(commands.length, 0);
  readings[1].level = 0.11;
  seen = Device.observeLevels(seen, readings, 3600000);
  check(device);
  assert.equal(commands.length, 1);
  assert.match(commands[0].at(-1), /11%/);
});

test('components notify independently, skip charging, and rearm only after recovery or disconnect', () => {
  const { check, commands, device, service } = setup();
  device.icon = 'audio-headphones';
  const left = { path: '/headphones/left', name: 'Left', percentage: 0.1 };
  const right = { path: '/headphones/right', name: 'Right', percentage: 0.05, state: 'charging' };
  service.power = { bluetoothBatteries: () => [left, right] };
  check(device);
  assert.equal(commands.length, 1);
  assert.match(commands[0].at(-1), /Left has 10%/);
  right.state = 'discharging';
  check(device);
  assert.match(commands[1].at(-1), /Right has 5%/);
  left.percentage = NaN;
  check(device);
  left.percentage = 0.09;
  check(device);
  assert.equal(commands.length, 2);
  left.percentage = 0.8;
  check(device);
  left.percentage = 0.12;
  check(device);
  assert.equal(commands.length, 3);
  device.connected = false;
  check(device);
  device.connected = true;
  check(device);
  assert.equal(commands.length, 5);
});

test('Bluetooth alert preference and threshold re-evaluate without replaying a warned device', () => {
  const { check, commands, device, service } = setup();
  service.bluetoothBatteryAlertsEnabled = false;
  check(device);
  assert.equal(commands.length, 0);
  service.bluetoothBatteryAlertsEnabled = true;
  service.bluetoothBatteryThreshold = 0.1;
  check(device);
  assert.equal(commands.length, 0);
  service.bluetoothBatteryThreshold = 0.2;
  check(device);
  assert.equal(commands.length, 1);
  service.bluetoothBatteryAlertsEnabled = false;
  check(device);
  service.bluetoothBatteryAlertsEnabled = true;
  check(device);
  assert.equal(commands.length, 1);
  device.battery = 0.3;
  check(device);
  device.battery = 0.19;
  check(device);
  assert.equal(commands.length, 2);
});
