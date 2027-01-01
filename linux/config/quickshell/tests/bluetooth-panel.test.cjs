const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const bar = fs.readFileSync(path.resolve(__dirname, '../Bar.qml'), 'utf8');
const center = fs.readFileSync(path.resolve(__dirname, '../ConnectivityCenter.qml'), 'utf8');
const bluetoothSettings = fs.readFileSync(path.resolve(__dirname, '../BluetoothSettings.qml'), 'utf8');
const wifiSettings = fs.readFileSync(path.resolve(__dirname, '../WifiSettings.qml'), 'utf8');

test('Bluetooth has its own bar target and independent hover/click/close lifecycle', () => {
  assert.match(bar, /property var bluetoothTarget: null/);
  assert.match(bar, /id: bluetoothCenter\s+bluetoothOnly: true/);
  assert.match(bar, /Accessible.name: "Network connections"/);
  assert.doesNotMatch(bar, /Wi-Fi and Bluetooth/);
  assert.match(bar, /Accessible.name: "Bluetooth"[^]*?onEntered:[^\n]*hostPanel.openBluetooth\(\)[^]*?onExited: bluetoothCenter.scheduleClose\(\)[^]*?onClicked: hostPanel.openBluetooth\(true\)/);
  assert.equal((bar.match(/module: "ConnectivityService.qml"/g) || []).length, 1);
  assert.match(bar, /wifiScanningEnabled: Qt\.binding\(\(\) => root.connectivityTarget !== null && root.connectivityTarget.visible/);
  assert.match(bar, /trafficMonitoringEnabled: Qt\.binding\(\(\) => root.connectivityTarget !== null && root.connectivityTarget.visible/);
});

const summary = vm.runInNewContext(`(${bar.match(/  function bluetoothSummary\([^]*?\n  \}/)[0]})`);

test('Bluetooth summary distinguishes adapter state from device connections', () => {
  const service = { bluetoothAvailable: true, bluetoothEnabled: false, connectedBluetoothDevices: [] };
  assert.equal(summary(null), 'Bluetooth status unavailable');
  assert.equal(summary({}), 'No Bluetooth adapter');
  assert.equal(summary(service), 'Bluetooth off');
  service.bluetoothBlocked = true;
  assert.equal(summary(service), 'Bluetooth blocked by hardware');
  assert.equal(summary({ ...service, bluetoothChanging: true }), 'Updating Bluetooth…');
  service.bluetoothEnabled = true;
  service.bluetoothConnecting = true;
  assert.equal(summary(service), 'Bluetooth on · No devices connected\nConnecting…\nAn adapter is hardware blocked');
});

test('Bluetooth hint prioritizes low batteries without reordering the service or retaining removed devices', () => {
  const devices = ['Headset', 'Keyboard', 'Mouse', 'Travel\npad'].map(name => ({ name }));
  const service = { bluetoothAvailable: true, bluetoothEnabled: true, connectedBluetoothDevices: devices,
    lowBattery: device => device.low };
  devices[3].low = true;
  assert.equal(summary(service), 'Bluetooth · 4 connected\nTravel pad · Battery low\nHeadset\nKeyboard\n+1 more');
  assert.equal(devices.pop().name, 'Travel\npad');
  assert.equal(summary(service), 'Bluetooth · 3 connected\nHeadset\nKeyboard\nMouse');
});

const routes = [
  ['showNotifications', 'notificationCenter', 'notificationCenterTarget'],
  ['openDateTime', 'todayCenter', 'todayCenterTarget'],
  ['openConnectivity', 'connectivityCenter', 'connectivityTarget'],
  ['openVpn', 'vpnCenter', 'vpnTarget'],
  ['openBluetooth', 'bluetoothCenter', 'bluetoothTarget'],
  ['openBattery', 'batteryCenter', 'batteryTarget'],
  ['openAudioOutput', 'audioOutputCenter', 'audioOutputTarget'],
];

function screen(root, calls, controlCenter) {
  const panel = { previewWindow: {}, cancelHoverClose: () => calls.push('cancel') };
  const loader = { acquire() {} };
  const context = vm.createContext({ hoverIntent: { stop() {} }, root, panel, hostPanel: panel, controlCenter, audioLoader: loader, todayLoader: loader, controlLoader: loader });
  function load(name) {
    const indent = ['closeOtherCenters', 'cancelPendingPanels'].includes(name) ? '  ' : '      ';
    const match = bar.match(new RegExp(`^${indent}function ${name}\\([^]*?\\n${indent}\\}`, 'm'));
    return vm.runInContext(`(${match[0]})`, context);
  }
  root.panelsByScreen ??= {};
  root.panelsByScreen[Object.keys(root.panelsByScreen).length] = panel;
  panel.cancelPending = load('cancelPending');
  root.cancelPendingPanels = load('cancelPendingPanels');
  root.closeOtherCenters = load('closeOtherCenters');
  panel.prepareOpen = load('prepareOpen');
  panel.openControlCenter = load('openControlCenter');
  for (const [method, name] of routes) {
    context[name] = { requestOpen: pin => calls.push([name, pin]), requestClose: () => calls.push(name) };
    panel[method] = load(method);
  }
  return context;
}

for (const [method, name, target] of routes) {
  test(`${name} hands off across screens and promotes a preview without closing itself`, () => {
    const calls = [];
    const root = {};
    const first = screen(root, calls, null);
    const second = screen(root, calls, { requestClose: () => calls.push('control') });
    first.panel[method]();
    assert.deepEqual(calls.splice(0), ['cancel', [name, false]]);
    second.panel[method]();
    assert.deepEqual(calls.splice(0), ['cancel', name, 'control', [name, false]]);
    second.panel[method](true);
    assert.deepEqual(calls, ['cancel', 'control', [name, true]]);
    assert.equal(root[target], second[name]);
  });
}

test('unavailable panels leave siblings alone and Control Center dismisses all targets', () => {
  const calls = [];
  const root = {};
  const s = screen(root, calls, { requestOpen: () => calls.push('control') });
  for (const [, name, target] of routes) root[target] = s[name];
  s.audioOutputCenter = null;
  s.panel.openAudioOutput();
  assert.deepEqual(calls, []);
  s.panel.openControlCenter();
  assert.deepEqual(calls, ['cancel', ...routes.map(([, name]) => name), 'control']);
});

test('Bluetooth-only presentation excludes network controls and network side effects', () => {
  assert.doesNotMatch(center, /vpnService/);
  assert.match(center, /title: bluetoothOnly \? "Bluetooth" : "Network"/);
  const network = fs.readFileSync(path.resolve(__dirname, '../NetworkControls.qml'), 'utf8');
  const bluetooth = fs.readFileSync(path.resolve(__dirname, '../BluetoothControls.qml'), 'utf8');
  assert.match(center, /controlsModule: bluetoothOnly \? "BluetoothControls.qml" : "NetworkControls.qml"/);
  assert.doesNotMatch(bluetooth, /vpnService|wifiEnabled|Quickshell.Networking/);
  assert.doesNotMatch(network, /bluetoothEnabled|Quickshell.Bluetooth/);
  assert.match(center, /settingsPage: bluetoothOnly \? "bluetooth" : "wifi"/);
});

test('Bluetooth and Wi-Fi devices share the same right-action entry layout', () => {
  assert.match(wifiSettings, /ConnectivityEntry \{[^]*?actionDelegate: Component/);
  assert.match(bluetoothSettings, /ConnectivityEntry \{[^]*?title: row\.deviceName[^]*?actionDelegate: Component/);
  assert.match(bluetoothSettings, /row\.connected \? "Disconnect" : row\.paired \? "Connect" : "Pair"/);
});

test('changing screens or opening settings cancels delayed panel loads', () => {
  const root = {};
  const first = screen(root, [], null);
  screen(root, [], null);
  first.todayLoader.pendingPin = true;
  first.controlLoader.pendingOpen = true;
  root.closeOtherCenters();
  assert.equal(first.todayLoader.pendingPin, null);
  assert.equal(first.audioLoader.pendingPin, null);
  assert.equal(first.controlLoader.pendingOpen, false);
});
