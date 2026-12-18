const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

function loadFunction(file, name, globals) {
  const source = fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
  const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  assert.ok(match, `Missing QML function ${name}`);
  return vm.runInNewContext(`(${match[0]})`, globals);
}

test('reopening Control Center cancels closing without resetting its position', () => {
  const popup = { visible: true, closePending: true };
  const content = { opacity: 0.6, y: 3 };
  let opened = false;
  const closeAnim = {
    running: true,
    stop() {
      assert.equal(popup.closePending, false);
      this.running = false;
    },
  };
  loadFunction('ControlCenter.qml', 'requestOpen', {
    popup, content, closeAnim,
    openAnim: { start() { opened = true; } },
  })();
  assert.equal(opened, true);
  assert.deepEqual(content, { opacity: 0.6, y: 3 });
});

test('opening a hidden Control Center initializes the entry animation', () => {
  const popup = { visible: false, closePending: false };
  const content = { opacity: 1, y: 0 };
  loadFunction('ControlCenter.qml', 'requestOpen', {
    popup, content, Design: { motion: { entryOpacity: 0.3 } },
    closeAnim: { running: false, stop() {} }, openAnim: { start() {} },
  })();
  assert.equal(popup.visible, true);
  assert.deepEqual(content, { opacity: 0.3, y: 10 });
});

test('brightness ignores duplicate changes while the previous command is applying', () => {
  const root = {
    brightnessBusy: true,
    notificationService: { showOsd() { assert.fail('Busy brightness must not show an OSD'); } },
  };
  const brightnessSet = { value: 0, running: true };
  loadFunction('Bar.qml', 'setBrightness', { root, brightnessSet })(75);
  assert.deepEqual(brightnessSet, { value: 0, running: true });
});

test('brightness slider shows a spinner while the DDC command is running', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  assert.match(source, /busy: popup\.controller\.brightnessBusy/);
  assert.match(source, /running: spinner\.visible/);
});

test('brightness slider previews its percentage while dragging and applies on release', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  assert.match(source, /property real previewValue: value/);
  assert.match(source, /Math\.round\(slider\.previewValue\) \+ "%"/);
  assert.match(source, /onPositionChanged: function\(mouse\)[^]*?slider\.previewValue =/);
  assert.match(source, /onReleased: \{[^]*?slider\.valueChangedByUser\(Math\.round\(slider\.previewValue\)\)/);
});

test('an unavailable brightness or GPU reading is distinct from an observed zero', () => {
  const parse = loadFunction('Bar.qml', 'readPercentage', {});
  for (const missing of [undefined, '', '  ', 'invalid', '-1', '101'])
    assert.ok(Number.isNaN(parse(missing)));
  assert.equal(parse('0\n'), 0);
  assert.equal(parse('42.5'), 42.5);
});

test('idle status distinguishes missing observations from an empty inhibitor list and uses the session timeout', () => {
  const parse = loadFunction('Bar.qml', 'readIdleInhibitors', {});
  const root = { preferences: { value: key => ({ 'idle.x11LockSeconds': 600, 'idle.lockSeconds': 125 })[key] } };
  const format = loadFunction('Bar.qml', 'formatIdleLockStatus', { root });
  assert.equal(format(parse('[]')), 'Idle lock: 10 min · no active inhibitor');
  assert.equal(parse('[{"who":"idle","what":"sleep"}]'), false);
  root.hyprlandSession = true;
  assert.equal(format(parse('[{"what":"sleep:idle"}]')), 'Idle lock: 125 s · inhibitor active');
  for (const text of ['', 'null', '[{}]', '[{"what":""}]'])
    assert.match(format(parse(text)), /inhibitors unavailable/);
});

test('failed system samples clear stale readings and break the CPU baseline', () => {
  const root = { previousCpuTotal: -1, readPercentage: loadFunction('Bar.qml', 'readPercentage', {}) };
  const sample = loadFunction('Bar.qml', 'applySystemSample', { root });
  sample('100 20\n200 50\n2\n0');
  sample('200 40\n200 50\n2\n0');
  assert.equal(root.cpuUsage, 80);
  assert.equal(root.memoryPercentage, 75);
  assert.equal(root.gpuUsage, 0);
  sample('');
  assert.equal(root.memoryTotalGib, 0);
  assert.ok([root.cpuUsage, root.gpuUsage, root.loadAverage].every(Number.isNaN));
  sample('300 60\n\n0\nabsent');
  assert.ok(Number.isNaN(root.cpuUsage));
  assert.equal(root.loadAverage, 0);
});

test('sensor temperature selection only accepts matching chips with usable readings', () => {
  const sensorTemperature = loadFunction('Bar.qml', 'sensorTemperature', {});
  const sensors = {
    'amdgpu-pci-c600': { edge: { temp1_input: 49 } },
    'k10temp-pci-00c3': { Tctl: { temp1_input: 67.375 } },
    'spd5118-i2c-16-50': { temp1: { temp1_input: 49.5 } },
  };

  assert.equal(sensorTemperature(sensors, /^(k10temp|coretemp|zenpower|cpu_thermal)/i), 67.375);
  assert.equal(sensorTemperature(sensors, /^(amdgpu|nouveau|nvidia)/i), 49);
  assert.equal(sensorTemperature(sensors, /^nvidia/i), null);
});

test('Control Center attaches temperature to each available processor label', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  assert.match(source, /title: "CPU" \+ \(popup\.controller\.cpuTemperatureAvailable/);
  assert.match(source, /title: "GPU" \+ \(popup\.controller\.gpuTemperatureAvailable \? " - " \+ Math\.round\(popup\.controller\.gpuTemperature\)/);
});

test('hover centers do not grab focus from their bar triggers', () => {
  for (const file of ['ControlCenter.qml', 'NotificationCenter.qml', 'AudioOutputCenter.qml']) {
    const source = fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
    assert.match(source, /grabFocus: false/);
  }
});

test('Control Center keeps tray content bounded and preserves hover menus', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  assert.match(source, /implicitHeight: Math\.min\(sections\.implicitHeight \+ 74, maxHeight\)/);
  assert.match(source, /anchors.topMargin: header.y \+ header.height \+ 10/);
  assert.match(source, /contentHeight: sections\.implicitHeight/);
  assert.match(source, /TrayModule/);
  assert.match(source, /else if \(!trayLoader\.item\?\.menuOpen\)/);
  assert.match(source, /trayLoader\.item\?\.closeMenu\(\)/);
});

test('tray module uses native icons and routes StatusNotifier actions', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'TrayModule.qml'), 'utf8');
  assert.match(source, /import Quickshell\.Services\.SystemTray/);
  assert.match(source, /readonly property var items: SystemTray\.items/);
  assert.match(source, /readonly property bool available: items\.values\.length > 0/);
  assert.match(source, /source: cell\.modelData\.icon/);
  assert.match(source, /sourceSize: Qt\.size\(24, 24\)/);
  assert.match(source, /cell\.modelData\.activate\(\)/);
  assert.match(source, /cell\.modelData\.secondaryActivate\(\)/);
  assert.match(source, /QsMenuAnchor/);
  assert.match(source, /menu: tray\.activeMenuItem \? tray\.activeMenuItem\.menu : null/);
});

test('platform tray menus run with QApplication support', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'shell.qml'), 'utf8');
  assert.match(source, /^\/\/\@ pragma UseQApplication/m);
});
