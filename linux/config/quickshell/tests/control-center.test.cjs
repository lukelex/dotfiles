const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { execFileSync } = require('node:child_process');
const os = require('node:os');
const { test } = require('node:test');

function loadFunction(file, name, globals) {
  const source = fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
  const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  assert.ok(match, `Missing QML function ${name}`);
  return vm.runInNewContext(`(${match[0]})`, globals);
}

test('reopening Control Center cancels pending dismissal before reversing the morph', () => {
  const popup = { visible: true, closePending: true };
  const morph = { progress: 0.6, animate(open) {
    assert.equal(popup.closePending, false);
    assert.equal(this.progress, 0.6);
    this.open = open;
  } };
  loadFunction('ControlCenter.qml', 'requestOpen', { popup, morph })();
  assert.equal(morph.open, true);
});

test('opening a hidden Control Center shows it before animating and ignores duplicate requests', () => {
  const popup = { visible: false, closePending: false };
  const events = [];
  const morph = { animate: open => events.push([popup.visible, open]) };
  const show = loadFunction('ControlCenter.qml', 'requestOpen', { popup, morph });
  show();
  show();
  assert.deepEqual(events, [[true, true]]);
});

test('hover re-entry reverses a morph but cannot reopen a panel dismissed for settings or a sibling', () => {
  const events = [];
  const popup = {
    visible: true, closePending: false, trigger: { containsMouse: false },
    panel: { cancelHoverClose: () => events.push('cancel') },
  };
  const globals = {
    popup, contentHover: { hovered: false }, morph: { animate: open => events.push(open) },
    trayLoader: { instance: { closeMenu: () => events.push('tray') } },
  };
  for (const name of ['requestOpen', 'requestClose', 'resumeHover'])
    popup[name] = loadFunction('ControlCenter.qml', name, globals);
  popup.trigger.containsMouse = true;
  popup.requestClose(true);
  popup.trigger.containsMouse = false;
  globals.contentHover.hovered = true;
  popup.requestClose(true);
  assert.deepEqual(events, []);
  globals.contentHover.hovered = false;
  popup.requestClose(true);
  popup.resumeHover();
  assert.deepEqual(events.splice(0), ['tray', false, 'cancel', true]);
  assert.equal(popup.closePending, false);
  popup.requestClose(true);
  popup.requestClose();
  popup.resumeHover();
  assert.deepEqual(events, ['tray', false, 'cancel']);
  assert.equal(popup.closePending, true);
});

test('Night mode waits for observed state, blocks duplicates and permits retry after failure', () => {
  let calls = 0;
  const root = { nightModeAvailable: true, nightModeEnabled: false, nightModeTarget: null,
    get nightModeBusy() { return this.nightModeTarget !== null; },
    preferences: { backend: { enabled: true } } };
  const globals = { root, nightStatus: { running: false },
    nightAction: { run() { calls++; return true; } },
    nightConfirmation: { restart() { this.running = true; }, stop() { this.running = false; } } };
  const toggle = loadFunction('Bar.qml', 'toggleNightMode', globals);
  const finish = loadFunction('Bar.qml', 'finishNightMode', globals);
  const observe = loadFunction('Bar.qml', 'applyNightStatus', globals);
  toggle();
  finish(true);
  toggle();
  assert.equal(calls, 1);
  assert.equal(root.nightModeEnabled, false);
  observe('LoadState=loaded\nActiveState=inactive');
  assert.match(root.nightModeError, /confirm/);
  toggle();
  finish(false);
  assert.match(root.nightModeError, /failed/);
  toggle();
  finish(true);
  observe('LoadState=loaded\nActiveState=active');
  assert.equal(root.nightModeEnabled, true);
  assert.equal(root.nightModeBusy, false);
  assert.equal(root.nightModeError, '');
  assert.equal(calls, 3);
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

test('system probe excludes guest ticks and keeps fields aligned on partial reads', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'system-status-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const script = fs.readFileSync(path.join(__dirname, '../scripts/system-status'), 'utf8')
    .replaceAll('/proc/', './').replace('/sys/class/drm/', './');
  const sample = () => execFileSync('bash', ['-c', script], { cwd: dir, encoding: 'utf8' })
    .trimEnd().split('\n').map(line => line.trim());
  fs.writeFileSync(path.join(dir, 'stat'), 'cpu 5000000000 2 3 4 5 6 7 8 99 100\ncpu0 1 2 3\n');
  fs.writeFileSync(path.join(dir, 'meminfo'), 'MemTotal: 1024 kB\nMemAvailable: 0 kB\n');
  fs.writeFileSync(path.join(dir, 'loadavg'), '0.42 0.25 0.12 1/100 123\n');
  assert.deepEqual(sample(), ['5000000035 9', '1024 0', '0.42', 'absent']);
  fs.writeFileSync(path.join(dir, 'stat'), 'cpu 1 2 3 4 5 bad 7 8\n');
  fs.writeFileSync(path.join(dir, 'meminfo'), '');
  fs.mkdirSync(path.join(dir, 'card1/device'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'card1/device/gpu_busy_percent'), '0\n');
  assert.deepEqual(sample(), ['', '', '0.42', '0']);
});

test('disk usage converts bytes to GiB and clears invalid or missing readings', () => {
  const root = { readPercentage: loadFunction('Bar.qml', 'readPercentage', {}) };
  const sample = loadFunction('Bar.qml', 'applySystemSample', { root });
  const total = 4 * 1024 ** 3;
  sample('', { total, free: total / 4 });
  assert.equal(root.diskUsage.usedGib, 3);
  assert.equal(root.diskUsage.totalGib, 4);
  for (const invalid of [undefined, null, { total: 0, free: 0 }, { total, free: total + 1 }, { total, free: -1 }]) {
    sample('', { total, free: 0 });
    assert.equal(root.diskUsage.usedGib, 4);
    sample('', invalid);
    assert.equal(root.diskUsage, null);
  }
});

test('reopening retains CPU readings until fresh samples replace them', () => {
  const source = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');
  const handler = source.match(/onControlCenterVisibleChanged: (\{[^]*?\n  \})/)[1];
  const root = {
    controlCenterVisible: false, previousCpuTotal: -1, previousCpuIdle: -1, cpuUsage: NaN,
    readPercentage: loadFunction('Bar.qml', 'readPercentage', {}),
    sensorTemperature: loadFunction('Bar.qml', 'sensorTemperature', {}),
  };
  const sample = root.applySystemSample = loadFunction('Bar.qml', 'applySystemSample', { root });
  const temperatures = loadFunction('Bar.qml', 'applyTemperatures', { root });
  sample('100 20');
  assert.ok(Number.isNaN(root.cpuUsage));
  sample('200 40');
  temperatures({ 'k10temp-pci-00c3': { Tctl: { temp1_input: 61 } } });
  vm.runInNewContext(handler, root);
  assert.equal(root.cpuTemperatureAvailable, true);
  assert.equal(root.cpuTemperature, 61);
  assert.equal(root.cpuUsage, 80);
  sample('1000 600');
  assert.equal(root.cpuUsage, 80);
  sample('1100 670');
  assert.equal(root.cpuUsage, 30);
  temperatures({});
  assert.equal(root.cpuTemperatureAvailable, false);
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

test('Control Center shows temperatures and load without expanding System', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  const system = source.split('id: systemMetrics')[1].split('OptionalModule {')[0];
  assert.doesNotMatch(system, /checkable:|chevron-right|\.checked/);
  const load = system.split('SystemUsage {')[0];
  assert.match(load, /text: "System"[^]*text: "Load \(1m\) +".*loadAverage/);
  assert.doesNotMatch(load, /visible:/);
  for (const name of ['CPU', 'GPU']) {
    const expression = system.match(new RegExp(`title: ("${name}"[\\s\\S]*?)\\s+value:`))[1];
    const title = new Function('popup', `return ${expression}`);
    const sensor = name.toLowerCase() + 'Temperature';
    const controller = { [sensor]: 52.6, [sensor + 'Available']: true };
    assert.equal(title({ controller }), `${name} - 53°C`);
    controller[sensor + 'Available'] = false;
    assert.equal(title({ controller }), name);
  }
});

test('hover centers use one non-grabbing preview window per bar', () => {
  const bar = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');
  assert.match(bar, /MorphPopup \{\s+id: previewWindow[^}]*grabFocus: false/);
  for (const file of ['ControlCenter.qml', 'PinnableCenter.qml', 'PrivacyHint.qml']) {
    const source = fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
    assert.match(source, /MorphPreview \{[^}]*window: popup.panel.previewWindow/);
  }
});

test('Control Center keeps tray content bounded and preserves hover menus', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'ControlCenter.qml'), 'utf8');
  assert.match(source, /height: Math\.min\(sections\.implicitHeight \+ 74, maxHeight\)/);
  assert.match(source, /maxHeight: Math\.max\(1, panel\.screen\.height - morph\.bodyTop - Design\.panel\.gap\)/);
  assert.match(source, /anchors.topMargin: header.y \+ header.height \+ 10/);
  assert.match(source, /contentHeight: sections\.implicitHeight/);
  assert.match(source, /TrayModule/);
  assert.match(source, /else if \(!trayLoader\.instance\?\.menuOpen && popup\.visible && !popup\.closePending\)/);
  assert.match(source, /trayLoader\.instance\?\.closeMenu\(\)/);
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

test('a deferred tray menu opens only for the original, still current menu handle', () => {
  const pending = [];
  const opened = [];
  let closed = 0;
  const tray = { panel: { cancelHoverClose() {} }, menuClosed() { closed++; } };
  const menuAnchor = { visible: false, open() { opened.push(tray.activeMenuItem); } };
  const globals = { tray, menuAnchor, Qt: { callLater: fn => pending.push(fn) } };
  tray.openMenu = loadFunction('TrayModule.qml', 'openMenu', globals);
  tray.closeMenu = loadFunction('TrayModule.qml', 'closeMenu', globals);
  const first = { hasMenu: true, menu: {} };
  const second = { hasMenu: true, menu: {} };
  tray.openMenu(first, {});
  first.menu = {};
  pending.shift()();
  assert.equal(tray.activeMenuCell, null);
  assert.equal(closed, 1);

  tray.openMenu(first, {});
  tray.closeMenu();
  pending.shift()();
  assert.equal(closed, 2);
  tray.openMenu(first, {});
  tray.openMenu(second, {});
  first.hasMenu = false;
  pending.forEach(fn => fn());
  assert.deepEqual(opened, [second]);
  assert.equal(closed, 2);
});

test('platform tray menus run with QApplication support', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'shell.qml'), 'utf8');
  assert.match(source, /^\/\/\@ pragma UseQApplication/m);
});
