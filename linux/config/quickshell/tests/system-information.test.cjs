const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const context = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../SystemInformation.js'), 'utf8'), context);
const normalize = data => JSON.parse(JSON.stringify(context.normalize(data)));

test('Rust refresh accepts ready rows directly and keeps the last snapshot on failure or timeout', () => {
  const source = fs.readFileSync(path.join(__dirname, '../SystemInformation.qml'), 'utf8');
  const page = { loading: false, error: '' };
  const fetch = { running: false };
  const ctx = vm.createContext(Object.assign(page, { page, fetch, nativeInfo: { enabled: true } }));
  const refresh = vm.runInContext(`(${source.match(/  function refresh\(\)[^]*?\n  \}/)[0]})`, ctx);
  const finish = vm.runInContext(`(${source.match(/  function finishNative\([^]*?\n  \}/)[0]})`, ctx);
  const snapshot = normalize([{ type: 'Title', result: { hostName: 'native' } }]);
  refresh();
  assert.equal(fetch.running, false);
  assert.equal(page.loading, true);
  finish(snapshot);
  assert.equal(page.snapshot, snapshot);
  for (const data of [null, {}, { hostname: 'bad', groups: [{}] }]) {
    page.loading = true;
    finish(data);
    assert.ok(page.error);
    assert.equal(page.loading, false);
    assert.equal(page.snapshot, snapshot);
  }
  finish({ ...snapshot, hostname: 'late' });
  assert.equal(page.snapshot, snapshot);
  ctx.nativeInfo.enabled = false;
  ctx.loading = false;
  refresh();
  assert.equal(fetch.running, true);
});

test('failed, crashed, malformed or timed-out fetches preserve the last good snapshot', () => {
  const source = fs.readFileSync(path.join(__dirname, '../SystemInformation.qml'), 'utf8');
  const page = { snapshot: { hostname: 'previous' } };
  const finish = vm.runInNewContext(`(${source.match(/  function finishFetch\([^]*?\n  \}/)[0]})`, {
    page, Information: { normalize },
  });
  const output = JSON.stringify([{ type: 'Title', result: { hostName: 'updated' } }]);
  for (const args of [[1, 0, output], [0, 1, output], [0, 0, '{']]) {
    page.loading = true;
    page.error = '';
    finish(...args);
    assert.ok(page.error);
    assert.equal(page.loading, false);
    assert.equal(page.snapshot.hostname, 'previous');
  }
  page.error = 'timeout';
  finish(0, 0, output);
  assert.equal(page.error, 'timeout');
  assert.equal(page.snapshot.hostname, 'previous');
  page.error = '';
  page.loading = true;
  finish(0, 0, output);
  assert.equal(page.snapshot.hostname, 'updated');
});

test('generic opening resets the destination while contextual shortcuts retain their section and anchor', () => {
  const source = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');
  const start = source.indexOf('  function openSystemSettings(');
  const end = source.indexOf('\n  }', start) + 4;
  const settings = { section: 'audio', open() {} };
  const root = {
    closeOtherCenters() {},
    panelsByScreen: {}, systemSettings: settings, focusedPanel() { return null; }
  };
  const routing = vm.createContext({ root, systemSettings: settings });
  vm.runInContext(source.slice(start, end), routing);
  routing.openSystemSettings(null);
  assert.equal(settings.section, 'system');
  routing.openSystemSettings(null, 'notifications');
  assert.equal(settings.section, 'notifications');
  routing.openSystemSettings(null, 'audio');
  assert.equal(settings.section, 'audio');
  routing.openSystemSettings(null, 'bluetooth');
  assert.equal(settings.section, 'bluetooth');
  routing.openSystemSettings(null, 'connectivityPreferences');
  assert.equal(settings.section, 'connectivity');
  assert.equal(settings.connectivityAnchor, 'preferences');
  routing.openSystemSettings(null, 'wifi');
  assert.equal(settings.connectivityAnchor, 'networks');
  routing.openSystemSettings(null);
  assert.equal(settings.section, 'system');
});

test('uses login shell and separates hardware and session information', () => {
  const info = normalize([
    { type: 'Title', result: { hostName: 'test-host', userShell: '/usr/bin/zsh' } },
    { type: 'Shell', result: { prettyName: 'quickshell' } },
    { type: 'DE', error: 'No DE found' },
    { type: 'WM', result: { prettyName: 'i3', protocolName: 'X11' } },
    { type: 'Uptime', result: { uptime: 90061000 } }
  ]);
  assert.equal(info.hostname, 'test-host');
  const session = info.groups.find(g => g.title === 'Desktop & session').rows;
  assert.equal(session.find(r => r.label === 'Login shell').value, '/usr/bin/zsh');
  assert.equal(session.find(r => r.label === 'Desktop').value, 'i3');
  assert.equal(session.find(r => r.label === 'Session').value, 'X11');
  assert.equal(session.find(r => r.label === 'Uptime').value, '1d 1h 1m');
});

test('groups shared Btrfs capacity without merging independent filesystems', () => {
  const info = normalize([{ type: 'Disk', result: [
    { mountFrom: '/dev/a', mountpoint: '/', filesystem: 'btrfs', bytes: { free: 50, total: 100 } },
    { mountFrom: '/dev/a', mountpoint: '/home', filesystem: 'btrfs', bytes: { free: 50, total: 100 } },
    { mountFrom: '/dev/b', mountpoint: '/data', filesystem: 'ext4', bytes: { used: 25, total: 100 } }
  ] }]);
  const disks = info.groups.find(g => g.title === 'Storage').rows;
  assert.equal(disks.length, 2);
  assert.equal(disks[0].label, '/, /home');
  assert.equal(disks[0].usage, 0.5);
  assert.equal(disks[0].value, '50 B / 100 B · 50% · btrfs');
  assert.equal(disks[1].usage, 0.25);
});

test('does not infer disk usage from missing or invalid free space', () => {
  const info = normalize([{ type: 'Disk', result: [
    { mountpoint: '/', bytes: { total: 100 } },
    { mountpoint: '/data', bytes: { total: 100, free: 120 } },
    { mountpoint: '/backup', bytes: { total: 100, free: -1 } }
  ] }]);
  const disks = info.groups.find(g => g.title === 'Storage').rows;
  for (const disk of disks) {
    assert.equal(disk.value, 'Unavailable');
    assert.equal(disk.usage, -1);
  }
});

test('invalid capacities never produce a percentage or a misleading usage bar', () => {
  const info = normalize([
    { type: 'Memory', result: { used: -2, total: 4 } },
    { type: 'Disk', result: [{ mountpoint: '/', bytes: { used: 7, total: 4 } }] },
    // The aggregate would look valid even though one device is impossible.
    { type: 'Swap', result: [{ used: 1, total: 0 }, { used: 2, total: 8 }] },
  ]);
  const metrics = info.groups.flatMap(group => group.rows).filter(r => ['Memory', 'Swap', '/'].includes(r.label));
  assert.equal(metrics.length, 3);
  for (const metric of metrics) {
    assert.equal(metric.value, 'Unavailable');
    assert.equal(metric.usage, -1);
  }
});

test('handles missing modules, zero swap and legacy versus per-device swap', () => {
  assert.throws(() => normalize(null));
  assert.throws(() => normalize([{ type: 'OS', error: 'failed' }]));
  const swapRow = result => normalize([{ type: 'Swap', result }]).groups[0].rows.find(r => r.label === 'Swap');
  assert.equal(swapRow([]).value, 'None');
  assert.equal(swapRow({ used: 50, total: 100 }).usage, 0.5);
  assert.equal(swapRow([{ used: 25, total: 100 }, { used: 75, total: 100 }]).usage, 0.5);
  const hardware = normalize([{ type: 'Title', result: {} }]).groups[0].rows;
  assert.equal(hardware.find(r => r.label === 'Memory').value, 'Unavailable');
  assert.equal(hardware.find(r => r.label === 'Swap').value, 'Unavailable');
  assert.equal(context.bytes(NaN), 'Unavailable');
});
