const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const source = ['Bar', 'PowerService', 'I3Adapter', 'HyprlandAdapter'].map(name => fs.readFileSync(path.join(__dirname, `../${name}.qml`), 'utf8')).join('\n');
const serviceSource = fs.readFileSync(path.join(__dirname, '../ConnectivityService.qml'), 'utf8');

test('wired connectivity is exposed and replaces a disconnected Wi-Fi icon', () => {
  assert.match(serviceSource, /readonly property bool ethernetConnected: service\._wiredDevices\.some\(device => device\.connected\)/);
  assert.match(serviceSource, /readonly property var _wiredDevices: Networking\.devices\.values\.filter\(device => device\.type === DeviceType\.Wired\)/);
  assert.match(source, /!root\.connectivity\.wifiConnected && root\.connectivity\.ethernetConnected \? "ethernet-port"/);
  assert.match(source, /root\.connectivity\.wifiConnected \|\| root\.connectivity\.ethernetConnected\) \? root\.foreground : root\.muted/);
});

test('network hint keeps links, signal and system internet status separate', () => {
  const summary = vm.runInNewContext(`(${source.match(/  function networkSummary\([^]*?\n  \}/)[0]})`);
  const wifiStrengthText = vm.runInNewContext(`(${serviceSource.match(/  function wifiStrengthText\([^]*?\n  \}/)[0].replace(': string', '')})`);
  const network = { wifiAvailable: true, wifiHardwareEnabled: true, wifiEnabled: true,
    wifiConnected: true, wifiSsid: 'Office\nGuest', wifiStrength: 0.5, wifiStrengthText,
    ethernetConnected: true, internetStatus: 'Sign-in required' };
  assert.equal(summary(network), 'Ethernet connected\nWi-Fi: Office Guest · Good signal\nSign-in required');
  network.ethernetConnected = false;
  network.internetStatus = 'Internet status unknown';
  network.wifiSsid = '';
  for (const wifiStrength of [0, NaN, -1, 32])
    assert.equal(summary({ ...network, wifiStrength }), 'Wi-Fi connected · Signal unknown\nInternet status unknown');
  network.wifiConnected = false;
  assert.equal(summary({ ...network, ethernetConnected: true, wifiConnecting: true }),
    'Ethernet connected\nWi-Fi connecting…\nInternet status unknown');
  assert.match(summary(network), /^Wi-Fi disconnected\n/);
  assert.match(summary({ ...network, wifiEnabled: false }), /^Wi-Fi off\n/);
  assert.match(summary({ ...network, wifiHardwareEnabled: false }), /^Wi-Fi blocked by hardware\n/);
  assert.match(summary({ ...network, wifiAvailable: false }), /^Wi-Fi unavailable\n/);
  assert.equal(summary(null), 'Network status unavailable');
});

test('power widget replaces the battery tooltip and supports profile-only systems', () => {
  const widget = source.match(/id: batteryWidget[^]*?\n        \}/)[0];
  assert.doesNotMatch(widget, /batteryWatts|batteryRateAvailable/);
  assert.match(widget, /visible: root\.batteryAvailable \|\| root\.powerProfileAvailable/);
  assert.match(widget, /BatteryIcon \{[^}]*visible: root\.batteryAvailable[^}]*percentage: root\.batteryPercentage/);
  assert.match(widget, /width: root\.batteryAvailable \? barBattery\.width : height/);
  assert.match(widget, /id: barBattery\s+height: parent\.height\s+width: charging \? implicitWidth : height/);
  assert.match(widget, /visible: !root\.batteryAvailable\s+source: root\.icon\("gauge"\)/);
  assert.match(widget, /onClicked: hostPanel.openBattery\(true\)/);
  assert.doesNotMatch(widget, /SettingsHint|batteryHover/);
  assert.doesNotMatch(fs.readFileSync(path.join(__dirname, '../ControlCenter.qml'), 'utf8'),
    /batteryAvailable|powerProfile/);
});

test('notification indicator reflects active notifications, not retained history', () => {
  assert.match(source, /visible: \(root\.notificationService\?\.popup\.length \?\? 0\) > 0/);
  assert.match(source, /active notifications/);
  assert.doesNotMatch(source, /visible: root\.notificationService\.history\.length > 0/);
});

test('resize mode follows i3 mode and Hyprland submap events with a themed bar indicator', () => {
  assert.match(source, /subscriptions: root\.hyprlandSession \? \[\] : \["mode", "binding", "window"\]/);
  assert.match(source, /root\.handleI3ModeEvent\(event\)\s+root\.handleI3BindingEvent\(event\)/);
  assert.match(source, /event\.name === "submap"[\s\S]*?String\(event\.data \|\| ""\) === "resize"/);
  assert.match(source, /color: root\.controlActive[\s\S]*?visible: root\.resizeMode/);
  assert.match(source, /text: "Resize"/);
  assert.ok(fs.existsSync(path.join(__dirname, '../../lucide/svg/scan-line.svg')));
});

test('resident battery warnings coalesce updates and fall back only when declined', () => {
  const calls = [];
  const root = { batteryAvailable: true, backend: { enabled: true }, batteryState: 'discharging' };
  const UPower = { displayDevice: { percentage: 0.157 } };
  const batteryWarnings = { running: false };
  const warningAction = {
    running: false,
    run(args) { calls.push(Array.from(args)); return this.running = true; }
  };
  for (const name of ['checkBatteryWarnings', 'finishWarnings']) {
    const fn = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0];
    root[name] = vm.runInNewContext(`(${fn})`, { root, UPower, batteryWarnings, warningAction });
  }
  root.checkBatteryWarnings();
  UPower.displayDevice.percentage = 0.14;
  root.checkBatteryWarnings();
  root.batteryState = 'charging';
  root.checkBatteryWarnings();
  warningAction.running = false;
  root.finishWarnings();
  assert.deepEqual(calls, [['battery', 'warn', 'discharging', '15.70000'],
                           ['battery', 'warn', 'charging', '14.00000']]);
  assert.equal(batteryWarnings.running, false);
  warningAction.running = false;
  warningAction.run = () => false;
  root.checkBatteryWarnings();
  assert.equal(batteryWarnings.running, true);
});

test('power-source changes notify once per transition after the battery is ready', () => {
  const match = source.match(/  function updatePowerSource\(\) \{[^]*?\n  \}/);
  assert.ok(match);
  assert.match(source, /function onOnBatteryChanged\(\) \{ root\.updatePowerSource\(\) \}/);
  assert.match(source, /function onReadyChanged\(\) \{ root\.updatePowerSource\(\); root\.checkBatteryWarnings\(\) \}/);

  const dismissed = [];
  const root = {
    previousOnBattery: null, quickshellScripts: '/scripts', batteryState: 'discharging',
    batteryPercentage: 72,
    refreshes: 0,
    refreshPanel() { this.refreshes++; },
    notificationService: { dismissTag: tag => dismissed.push(tag) },
    updateBatteryStatus() { this.batteryAvailable = UPower.displayDevice.ready; },
  };
  const UPower = { onBattery: false, displayDevice: { ready: false, isPresent: true, percentage: 0.724 } };
  const powerNotification = { command: null, running: false };
  const batteryWarnings = { running: false };
  const updatePowerSource = vm.runInNewContext(`(${match[0]})`, { root, UPower, powerNotification, batteryWarnings });

  updatePowerSource();
  assert.equal(root.previousOnBattery, null);
  UPower.displayDevice.ready = true;
  updatePowerSource();
  assert.equal(powerNotification.command, null);
  assert.deepEqual(dismissed, []);
  UPower.onBattery = true;
  updatePowerSource();
  assert.deepEqual(Array.from(powerNotification.command), ['/scripts/battery', 'power', 'unplugged', '72', 'discharging']);
  assert.deepEqual(dismissed, []);
  assert.equal(batteryWarnings.running, true);
  powerNotification.running = false;
  updatePowerSource();
  assert.equal(powerNotification.running, false);
  assert.equal(root.refreshes, 1);
  UPower.onBattery = false;
  updatePowerSource();
  assert.deepEqual(Array.from(powerNotification.command), ['/scripts/battery', 'power', 'plugged', '72', 'discharging']);
  assert.deepEqual(dismissed, ['battery']);
  dismissed.length = 0;
  updatePowerSource();
  assert.deepEqual(dismissed, []);
});

test('UPower battery changes update charge, state, health, and time without polling', () => {
  const stateNames = {
    Unknown: 0, Charging: 1, Discharging: 2, Empty: 3, FullyCharged: 4,
    PendingCharge: 5, PendingDischarge: 6,
  };
  const context = vm.createContext({
    UPowerDeviceState: stateNames,
    UPower: { displayDevice: {
      ready: true, isPresent: true, percentage: 0.934, state: 2,
      healthSupported: true, healthPercentage: 87.6,
      timeToEmpty: 3660, timeToFull: 0,
    } },
  });
  const root = { batteryAvailable: false, batteryHealthAvailable: false };
  for (const name of ['batteryStateName', 'formatBatteryTime']) {
    const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
    assert.ok(match, `Missing ${name}`);
    root[name] = vm.runInContext(`(${match[0]})`, context);
  }
  context.root = root;
  const updateMatch = source.match(/  function updateBatteryStatus\([^]*?\n  \}/);
  assert.ok(updateMatch);
  root.updateBatteryStatus = vm.runInContext(`(${updateMatch[0]})`, context);
  root.updateBatteryStatus();

  assert.equal(root.batteryPercentage, 93);
  assert.equal(root.batteryState, 'discharging');
  assert.equal(root.batteryTime, '1 hr 1 min');
  assert.equal(root.batteryHealthAvailable, true);
  assert.equal(root.batteryHealth, 87.6);
  assert.match(source, /function onPercentageChanged\(\) \{ root\.updateBatteryStatus\(\); root\.checkBatteryWarnings\(\) \}/);
  assert.doesNotMatch(source, /interval: 30000\n\s+running: true\n\s+repeat: true\n\s+onTriggered: batteryStatus/);
});

test('power panel and settings use the live battery reading', () => {
  for (const name of ['PowerControls', 'SystemSettings']) {
    const qml = fs.readFileSync(path.join(__dirname, `../${name}.qml`), 'utf8');
    assert.match(qml, /BatteryIcon \{[^}]*percentage: controller.batteryPercentage[^}]*charging: controller.batteryState/);
  }
});

test('VPN lifecycle is independent of local control status polling', () => {
  assert.match(source, /module: "VpnService\.qml"/);
  assert.doesNotMatch(source, /nordvpn status|vpn_status/);
});
