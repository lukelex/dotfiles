const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const { spawnSync, execFile } = require('node:child_process');
const execute = require('node:util').promisify(execFile);
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

function inventory(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'storage-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const config = path.resolve(__dirname, '../../system-settings');
  const file = path.join(dir, 'preferences.json');
  const data = JSON.parse(fs.readFileSync(path.join(config, 'preferences.json')));
  data.storage.usbAutomount = true;
  fs.writeFileSync(file, JSON.stringify(data));
  const env = { ...process.env, QS_STORAGE_UTIL_LINUX: '1', PATH: `${dir}:/usr/bin:/bin`, XDG_RUNTIME_DIR: dir,
    DBUS_SYSTEM_BUS_ADDRESS: `unix:path=${dir}/absent`,
    DOTFILES_PREFERENCES: file, FSTAB: '{"filesystems":[]}', MOUNTS: '{"filesystems":[]}' };
  fs.writeFileSync(path.join(dir, 'lsblk'), `#!/bin/sh
echo '{"blockdevices":[{"type":"disk","disk-seq":9007199254740993,"name":"fixture","tran":"usb","path":"/dev/example","children":[{"type":"part","path":"/dev/example1"}]}]}'
`, { mode: 0o755 });
  fs.writeFileSync(path.join(dir, 'findmnt'), `#!/bin/sh
if [ "$1" = --fstab ]; then
  if [ -n "$FAIL" ]; then printf '%s' "$FAIL" >&2; exit 1; fi
  if [ -z "$FSTAB" ]; then exit 1; fi
  echo "$FSTAB"
else
  touch "$XDG_RUNTIME_DIR/queried"
  echo "$MOUNTS"
fi
`, { mode: 0o755 });
  const binary = process.env.QS_TEST_RUST_BACKEND;
  for (const name of ['umount', 'udisksctl']) {
    fs.writeFileSync(path.join(dir, name), `#!/bin/sh
printf '%s\\n' "$@" > "$XDG_RUNTIME_DIR/action"
if [ -n "$ACTION_FAIL" ]; then exit 1; fi
`, { mode: 0o755 });
  }
  const run = (...args) => spawnSync(binary || 'python3',
    binary ? ['usb-storage', ...args] : ['-B', '-S', path.join(config, 'usb-storage.py'), ...args],
    { env, encoding: 'utf8', timeout: 5000 });
  return { run, file, data, env, queried: () => fs.existsSync(path.join(dir, 'queried')) };
}

// The native equivalent runs against a private UDisks service in backend/tests/automount.rs.
test('startup respects automount preference and reuses the managed process', {skip: !!process.env.QS_TEST_RUST_BACKEND}, t => {
  const { run, env, file, data } = inventory(t);
  const pidfile = path.join(env.XDG_RUNTIME_DIR, `dotfiles-usb-storage-${process.getuid()}.pid`);
  fs.writeFileSync(path.join(env.XDG_RUNTIME_DIR, 'udiskie'), '#!/usr/bin/python3\nimport time\ntime.sleep(5)\n', { mode: 0o755 });
  data.storage.usbAutomount = false;
  fs.writeFileSync(file, JSON.stringify(data));
  assert.equal(run('startup').status, 0);
  assert.equal(fs.existsSync(pidfile), false);
  data.storage.usbAutomount = true;
  fs.writeFileSync(file, JSON.stringify(data));
  assert.equal(run('startup').status, 0);
  const pid = fs.readFileSync(pidfile, 'utf8');
  assert.match(pid, /^\d+$/);
  assert.equal(run('startup').status, 0);
  assert.equal(fs.readFileSync(pidfile, 'utf8'), pid);
  assert.equal(fs.existsSync(path.join(env.XDG_RUNTIME_DIR, 'action')), false);
  assert.equal(run('automount', 'on').status, 0);
  assert.equal(fs.readFileSync(pidfile, 'utf8'), pid);
  assert.equal(fs.readFileSync(path.join(env.XDG_RUNTIME_DIR, 'action'), 'utf8'), 'mount\n--block-device\n/dev/example1\n');
  assert.equal(run('automount', 'off').status, 0);
  assert.equal(fs.existsSync(pidfile), false);
});

test('stale PID is ignored and a failed automounter is never registered', t => {
  const { run, env } = inventory(t);
  const pidfile = path.join(env.XDG_RUNTIME_DIR, `dotfiles-usb-storage-${process.getuid()}.pid`);
  fs.writeFileSync(pidfile, String(process.pid));
  fs.writeFileSync(path.join(env.XDG_RUNTIME_DIR, 'udiskie'), '#!/bin/sh\nexit 1\n', { mode: 0o755 });
  assert.equal(run('startup').status, 1);
  assert.equal(fs.existsSync(pidfile), false);
});

test('mixed concurrent startup requests reuse an existing legacy owner', {skip: !process.env.QS_TEST_RUST_BACKEND}, async t => {
  const { run, env } = inventory(t);
  const dir = env.XDG_RUNTIME_DIR;
  fs.writeFileSync(path.join(dir, 'udiskie'), `#!/usr/bin/python3
import os, time
with open(os.environ['XDG_RUNTIME_DIR']+'/starts', 'a') as log:
  print(os.getpid(), file=log)
time.sleep(5)
`, { mode: 0o755 });
  await execute('python3', ['-B', path.resolve(__dirname, '../../system-settings/usb-storage.py'), 'startup'], {env, timeout: 3000});
  await Promise.all([
    execute(process.env.QS_TEST_RUST_BACKEND, ['usb-storage', 'startup'], {env, timeout: 3000}),
    execute('python3', ['-B', path.resolve(__dirname, '../../system-settings/usb-storage.py'), 'startup'], {env, timeout: 3000}),
  ]);
  const pid = fs.readFileSync(path.join(dir, `dotfiles-usb-storage-${process.getuid()}.pid`), 'utf8');
  assert.equal(fs.readFileSync(path.join(dir, 'starts'), 'utf8'), pid + '\n');
  assert.equal(run('automount', 'off').status, 0);
});

test('storage actions preserve target arguments and propagate command failure', t => {
  const { run, env } = inventory(t);
  const args = () => fs.readFileSync(path.join(env.XDG_RUNTIME_DIR, 'action'), 'utf8').trim().split('\n');
  for (const action of ['mount', 'unmount']) {
    assert.equal(run(action, '/dev/example1').status, 0);
    assert.deepEqual(args(), [action, '--block-device', '/dev/example1']);
  }
  env.FSTAB = env.MOUNTS = JSON.stringify({ filesystems: [{ target: '/mnt/test share', fstype: 'nfs' }] });
  assert.equal(run('unmount-fstab', '/mnt/test share').stdout.trim(), 'Unmounted /mnt/test share');
  assert.deepEqual(args(), ['--', '/mnt/test share']);
  env.ACTION_FAIL = 'yes';
  assert.equal(run('mount', '/dev/example1').status, 1);
});

if (process.env.QS_TEST_RUST_BACKEND) {
  test('a captured disk generation rejects a replacement at the same path', t => {
    const { run, env } = inventory(t);
    assert.equal(run('mount', '/dev/example1', '9007199254740992').status, 1);
    assert.equal(fs.existsSync(path.join(env.XDG_RUNTIME_DIR, 'action')), false);
    assert.equal(run('mount', '/dev/example1', '9007199254740993').status, 0);
    assert.equal(fs.existsSync(path.join(env.XDG_RUNTIME_DIR, 'action')), true);
  });
  test('disappearing volumes and system mounts never reach action commands', t => {
    const { run, env } = inventory(t);
    env.FSTAB = env.MOUNTS = JSON.stringify({ filesystems: [{ target: '/home' }] });
    assert.equal(run('unmount', '/dev/stale').status, 1);
    assert.equal(run('unmount-fstab', '/home').status, 1);
    assert.equal(fs.existsSync(path.join(env.XDG_RUNTIME_DIR, 'action')), false);
  });
}

test('an empty fstab preserves USB volumes but a failed read rejects the snapshot', t => {
  const { run, env } = inventory(t);
  env.FSTAB = '';
  const state = JSON.parse(run('snapshot').stdout);
  assert.equal(state.devices[0].volumes[0].path, '/dev/example1');
  assert.deepEqual(state.fstabMounts, []);
  env.FAIL = 'read error';
  const failed = run('snapshot');
  assert.equal(failed.status, 1);
  assert.equal(failed.stdout, '');
});

test('only eligible fstab targets need a live mount lookup, excluding autofs placeholders', t => {
  const { run, env, queried } = inventory(t);
  const entries = [{ target: '/' }, { target: '/var/lib' }, { target: '/tmp', fstype: 'tmpfs' }];
  env.FSTAB = JSON.stringify({ filesystems: entries });
  assert.deepEqual(JSON.parse(run('snapshot').stdout).fstabMounts, []);
  assert.equal(queried(), false);
  entries.push({ target: '/mnt/share' }, { target: '/mnt/idle' }, { target: '/mnt/offline' });
  env.FSTAB = JSON.stringify({ filesystems: entries });
  env.MOUNTS = JSON.stringify({ filesystems: [
    { target: '/mnt/share', source: 'server:/share', fstype: 'nfs' },
    { target: '/mnt/idle', fstype: 'autofs' }, { target: '/mnt/unlisted', fstype: 'ext4' },
  ] });
  assert.deepEqual(JSON.parse(run('snapshot').stdout).fstabMounts,
    [{ target: '/mnt/share', source: 'server:/share', filesystem: 'nfs' }]);
  assert.equal(queried(), true);
});

test('storage uses validated preferences and updates only the automount key', t => {
  const { run, file, data } = inventory(t);
  assert.equal(JSON.parse(run('snapshot').stdout).automount, true);
  assert.equal(run('automount', 'off').status, 0);
  data.storage.usbAutomount = false;
  assert.deepEqual(JSON.parse(fs.readFileSync(file)), data);
  assert.equal(JSON.parse(run('snapshot').stdout).automount, false);
  data.storage.usbAutomount = 'false';
  fs.writeFileSync(file, JSON.stringify(data));
  assert.equal(run('snapshot').status, 1);
});

test('Rust storage ignores stale results and never replays interrupted actions', () => {
  const source = fs.readFileSync(path.resolve(__dirname, '../UsbStorageService.qml'), 'utf8');
  const sent = [];
  const context = vm.createContext({
    backend: { enabled: true }, channel: { request: data => sent.push(data) },
    writer: {}, ready: true, busy: false, requestId: 0, visible: true, obsolete: false,
    devices: [], fstabMounts: [], changing() {},
  });
  for (const name of ['run', 'receive', 'interrupt', 'acceptSnapshot'])
    vm.runInContext(source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0], context);
  const snapshot = { devices: [], fstabMounts: [], automount: true };
  const result = { event: 'result', path: '/dev/example', id: 1, message: 'Mounted', error: '' };
  context.run('mount', result.path, '9007199254740993');
  assert.equal(sent[0].identity, '9007199254740993');
  context.receive(snapshot);
  context.receive({ ...result, id: 2 });
  context.receive({ ...result, path: '/dev/other' });
  assert.equal(context.busy, true);
  context.receive(result);
  assert.equal(context.ready, false);
  context.run('unmount', result.path, '12');
  assert.equal(sent.length, 1);
  context.receive(snapshot);
  context.run('unmount', result.path, '12');
  context.interrupt();
  context.receive({ ...result, id: 2 });
  context.receive(snapshot);
  assert.match(context.actionError, /Check the device/);
  assert.equal(context.result, '');
  assert.equal(sent.length, 2);
});

test('a snapshot started before an action never restores old mounts or messages', () => {
  const source = fs.readFileSync(path.resolve(__dirname, '../UsbStorageService.qml'), 'utf8');
  const calls = [];
  const context = vm.createContext({
    devices: [], fstabMounts: [], visible: true, requestId: 0,
    channel: { request: req => { calls.push(req.path); return true; } },
    busy: false, result: 'Previous success', changing: () => calls.push('changed'),
  });
  for (const name of ['run', 'acceptSnapshot', 'receive'])
    vm.runInContext(source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0], context);
  const data = JSON.stringify({ devices: [{ id: 'a', volumes: [] }], fstabMounts: [], automount: false });
  context.acceptSnapshot(data);
  context.acceptSnapshot(data);
  context.run('mount', '/dev/example');
  assert.equal(context.result, '');
  context.receive({ devices: [], fstabMounts: [], automount: false });
  context.receive({ event: 'result', id: 0, path: '/dev/example', message: 'stale', error: '' });
  assert.equal(context.busy, true);
  assert.equal(context.devices.length, 1);
  assert.equal(context.result, '');
  context.receive({ event: 'result', id: 1, path: '/dev/example', message: 'mounted', error: '' });
  assert.equal(context.result, 'mounted');
  assert.deepEqual(calls, ['changed', '/dev/example']);
});
