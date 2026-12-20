const assert = require('node:assert/strict');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const read = name => fs.readFileSync(path.join(__dirname, '..', name), 'utf8');

function displayReader() {
  const source = read('MonitorService.qml');
  const service = {
    snapshot: { session: 'x11', outputs: [], profiles: [], pending: null }, draft: [],
    selectedOutput: 0, selectedProfile: '', dirty: false, error: '', action: '',
  };
  const context = vm.createContext(service);
  service.service = service;
  for (const name of ['acceptSnapshot', 'resetDraft', 'snap', 'move', 'refresh', 'run', 'finishRead']) {
    const fn = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0];
    service[name] = vm.runInContext(`(${fn})`, context);
  }
  service.size = () => ({ width: 1920, height: 1080 });
  return service;
}

test('the drag outline predicts edge snapping without changing the draft', () => {
  const service = displayReader();
  service.draft = [{ enabled: true, x: 0, y: 0 }, { enabled: true, x: 0, y: 1080 }];
  const position = service.snap(1, 1890, 35);
  assert.deepEqual({ ...position }, { x: 1920, y: 0 });
  assert.equal(service.dirty, false);
  assert.equal(service.draft[1].y, 1080);
  service.move(1, 1890, 35);
  assert.deepEqual({ ...service.draft[1] }, { enabled: true, ...position });
});

const display = { connector: 'DP-1', enabled: true, mode: '1920x1080', scale: 1, x: 0, y: 0 };
const snapshot = changes => JSON.stringify({ session: 'x11', outputs: [display], profiles: [], pending: null, ...changes });

test('a resident read gates standalone writes and takes priority over fallback polling', () => {
  const service = displayReader();
  let requests = 0;
  Object.assign(service, {
    helper: ['qs-backend', 'monitors'], reader: { running: false }, writer: { running: false },
    snapshots: { request() { requests++; return true; } },
    awaitingSnapshot: false, refreshQueued: false, busy: false, queuedCommand: null,
  });
  Object.defineProperty(service, 'reading', { get: () => service.awaitingSnapshot || service.reader.running });
  service.refresh();
  service.refresh();
  assert.equal(requests, 1);
  assert.equal(service.reader.running, false);
  service.run('revert', 'trial');
  assert.equal(service.writer.running, false);
  service.awaitingSnapshot = false;
  service.finishRead('', true, 'unavailable');
  assert.equal(service.writer.running, true);
  assert.deepEqual([...service.writer.command], [...service.helper, 'revert', 'trial', '']);
});

test('display polls preserve drafts and link details until explicit reload or topology change', () => {
  const service = displayReader();
  const read = changes => service.acceptSnapshot(snapshot(changes), false, '');
  read();
  const original = service.draft;
  service.linkDetails = { connector: 'DP-1' };
  read({ automatic: false });
  assert.equal(service.draft, original);
  service.move(0, 100, 10);
  assert.equal(service.snapshot.outputs[0].x, 0);
  read({ automatic: false });
  assert.equal(service.draft[0].x, 100);
  assert.ok(service.linkDetails);
  const unplug = { outputs: [] };
  read(unplug);
  assert.equal(service.linkDetails, null);
  assert.match(service.error, /displays changed/);
  assert.equal(service.draft[0].x, 100);
  service.resetAfterRead = true;
  read(unplug);
  assert.equal(service.draft.length, 0);
  assert.equal(service.dirty, false);
  assert.equal(service.error, '');
});

test('failed or incomplete monitor reads cannot end a trial or consume a queued reset', () => {
  const service = displayReader();
  const trial = snapshot({ pending: { token: 'trial', deadline: 123 } });
  service.acceptSnapshot(trial, false, '');
  service.move(0, 72, 0);
  service.resetAfterRead = true;
  service.preserveProfileAfterRead = true;
  service.selectedProfile = 'desk';
  service.acceptSnapshot(snapshot(), true, 'failed probe');
  assert.equal(service.error, 'failed probe');
  for (const bad of ['null', '{', snapshot({ pending: {} }), snapshot({ outputs: [null] }), snapshot({ session: 'wayland' })]) {
    service.acceptSnapshot(bad, false, '');
    assert.equal(service.snapshot.pending.token, 'trial');
    assert.equal(service.draft[0].x, 72);
    assert.equal(service.resetAfterRead, true);
  }
  service.acceptSnapshot(snapshot(), false, '');
  assert.equal(service.error, '');
  assert.equal(service.selectedProfile, 'desk');
  assert.equal(service.draft[0].x, 0);
  assert.equal(service.resetAfterRead, false);
  service.acceptSnapshot(trial, false, '');
  service.move(0, 42, 0);
  service.acceptSnapshot(snapshot(), false, '');
  assert.equal(service.selectedProfile, '');
  assert.equal(service.dirty, false);
});

test('quick profile activation revalidates availability and preserves pending or dirty work', () => {
  const source = read('MonitorService.qml').match(/  function activateProfile\(name\) \{[^]*?\n  \}/)[0];
  const calls = [];
  const context = {
    busy: false, pending: false, dirty: false, error: '', draft: [{ connector: 'DP-1' }],
    snapshot: { session: 'x11', profiles: [{ name: 'desk', available: true, session: 'x11', current: false }] },
    chooseProfile: name => calls.push(['choose', name]), run: (...args) => calls.push(args),
  };
  const activate = vm.runInNewContext(`(${source})`, context);
  activate('desk');
  assert.deepEqual(calls, [['choose', 'desk'], ['apply', JSON.stringify(context.draft)]]);
  for (const flag of ['busy', 'pending', 'dirty']) {
    calls.length = 0;
    context[flag] = true;
    activate('desk');
    assert.equal(calls.length, 0);
    context[flag] = false;
  }
  for (const change of [{ available: false }, { session: 'wayland' }, { current: true }]) {
    context.snapshot.profiles[0] = { name: 'desk', available: true, session: 'x11', current: false, ...change };
    activate('desk');
    assert.equal(calls.length, 0);
  }
  activate('missing');
  assert.equal(calls.length, 0);
});

test('identify sends screen-specific labels to the shared OSD without creating windows', () => {
  const source = read('MonitorIdentify.qml');
  const calls = [];
  const identify = vm.runInNewContext(`(${source.match(/  function identify\(\) \{[^]*?\n  \}/)[0]})`, {
    Quickshell: { screens: [{ name: 'DP-1' }, { name: 'eDP-1' }, { name: 'new' }] },
    rootIdentify: { outputs: [{ connector: 'eDP-1' }, { connector: 'DP-1' }],
      controller: { notificationService: { showOsd: (...args) => calls.push(args) } } },
  });
  identify();
  assert.equal(calls[0][0], 'Monitor');
  assert.deepEqual(JSON.parse(JSON.stringify(calls[0][4])), { 'DP-1': '2 · DP-1', 'eDP-1': '1 · eDP-1', new: 'new' });
  assert.doesNotMatch(source, /PanelWindow|PopupWindow/);
});

test('monitor backend validates profiles, coordinates native adapters, and independently rolls back trials', () => {
  const result = spawnSync('python3', [path.resolve(__dirname, '../../system-settings/test_monitors.py')], {
    encoding: 'utf8', timeout: 30000, env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1' },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});
