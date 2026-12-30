const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../SystemPreferences.qml'), 'utf8');

function fixture() {
  const sent = [];
  const prefs = vm.createContext({
    backend: { enabled: true }, current: [], queue: [], requestId: 0, acceptedDescription: 0,
    reloadPending: false, reloadTimer: { stop() {} }, errorKeys: [], busy: false,
    settingsChannel: { generation: 1, request(data) { sent.push(data.command); return true; } },
    unknownKey: false, restartedForSchema: false, validator: { running: false },
    acceptSnapshot() {}, sent,
  });
  for (const name of ['runNext', 'complete', 'finishValidation']) {
    const fn = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
    vm.runInContext(fn[0], prefs);
  }
  return prefs;
}

test('unknown keys reconnect once only when the installed backend validates the file', () => {
  const p = fixture();
  let restarts = 0;
  p.backend.restart = () => restarts++;
  const fail = () => {
    p.reloadPending = true;
    p.runNext();
    p.complete('', 'Unknown preference key');
  };
  fail();
  assert.equal(p.validator.running, true);
  p.finishValidation(false);
  assert.equal(restarts, 0);
  fail();
  p.finishValidation(true);
  assert.equal(restarts, 1);
  fail();
  p.finishValidation(true);
  assert.equal(restarts, 1);
});

test('an interrupted patch is reconciled before pending actions without replay', () => {
  const p = fixture();
  p.queue.push(['patch', '{"input.repeatRate":22}', '{"input.repeatRate":35}'], ['apply', 'idle']);
  p.runNext();
  p.runNext();
  assert.equal(p.sent.length, 1);
  assert.equal(p.sent[0].length, 3);
  p.settingsChannel.generation = 0;
  p.complete('', 'Interrupted');
  assert.equal(p.busy, false);
  assert.equal(p.retryCommand.length, 0);
  assert.equal(p.errorKeys[0], 'input.repeatRate');
  p.settingsChannel.generation = 2;
  p.runNext();
  p.complete('{}', '');
  p.complete('', '');
  assert.deepEqual(p.sent.map(command => command[0]), ['patch', 'describe', 'apply']);
  assert.equal(p.error, 'Interrupted');
});

test('failed applies retain their retry target and oversized edits never block the channel', () => {
  const p = fixture();
  p.queue.push(['apply', 'input']);
  p.runNext();
  p.complete('', 'Apply failed');
  assert.equal(p.retryCommand[1], 'input');
  p.queue.push(p.retryCommand);
  p.runNext();
  p.complete('', '');
  assert.equal(p.error, '');
  p.queue.push(['patch', JSON.stringify({ 'weather.city': '東'.repeat(24000) })]);
  p.runNext();
  assert.match(p.error, /too large/);
  assert.equal(p.sent.at(-1)[0], 'describe');
  p.complete('{}', '');
  assert.equal(p.busy, false);
});
