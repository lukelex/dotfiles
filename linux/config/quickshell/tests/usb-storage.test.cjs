const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const { spawnSync } = require('node:child_process');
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
  const env = { ...process.env, PATH: `${dir}:/usr/bin:/bin`, XDG_RUNTIME_DIR: dir,
    DOTFILES_PREFERENCES: file, FSTAB: '{"filesystems":[]}', MOUNTS: '{"filesystems":[]}' };
  fs.writeFileSync(path.join(dir, 'lsblk'), `#!/bin/sh
echo '{"blockdevices":[{"type":"disk","name":"fixture","tran":"usb","path":"/dev/example","children":[{"type":"part","path":"/dev/example1"}]}]}'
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
  const run = (...args) => spawnSync('python3', ['-B', '-S', path.join(config, 'usb-storage.py'), ...args],
    { env, encoding: 'utf8', timeout: 5000 });
  return { run, file, data, env, queried: () => fs.existsSync(path.join(dir, 'queried')) };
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

test('a snapshot started before an action never restores old mounts or messages', () => {
  const source = fs.readFileSync(path.resolve(__dirname, '../UsbStorageService.qml'), 'utf8');
  const calls = [];
  const context = vm.createContext({
    devices: [], fstabMounts: [], reader: { running: true }, writer: {}, helper: 'fixture',
    busy: false, obsolete: false, result: 'Previous success', Qt: { callLater: fn => fn() },
    service: { refresh: () => calls.push('refresh') }, changing: () => calls.push('changed'),
  });
  for (const name of ['run', 'acceptSnapshot'])
    vm.runInContext(source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0], context);
  const data = JSON.stringify({ devices: [{ id: 'a', volumes: [] }], fstabMounts: [], automount: false });
  context.acceptSnapshot(data);
  context.acceptSnapshot(data);
  context.run('mount', '/dev/example');
  assert.equal(context.result, '');
  context.busy = false;
  context.acceptSnapshot('bad stale response');
  assert.equal(context.readError, '');
  assert.deepEqual(calls, ['changed', 'refresh']);
});
