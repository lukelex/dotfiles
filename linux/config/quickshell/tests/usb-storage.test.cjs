const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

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
