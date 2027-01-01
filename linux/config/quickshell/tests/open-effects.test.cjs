const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

function setup() {
  const source = fs.readFileSync(path.resolve(__dirname, '../OpenEffectsService.qml'), 'utf8');
  const context = vm.createContext({ available: true, bypass: false, pending: false,
    service: { probe: { reading: false } },
    query: { running: true }, action: {} });
  for (const name of ['toggle', 'startToggle', 'finishQuery', 'finishToggle'])
    vm.runInContext(source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0], context);
  return context;
}

test('resident toggle waits for confirmation and never replays a failed action', () => {
  const s = setup();
  const calls = [];
  s.service.probe.enabled = true;
  s.query.running = false;
  s.resident = { run(args) { calls.push(Array.from(args)); return true; } };
  let refreshes = 0;
  s.refresh = () => refreshes++;
  s.toggle();
  s.finishToggle(0);
  assert.equal(s.pending, true);
  s.finishQuery('passthrough on (all effects bypassed)');
  assert.equal(s.pending, false);
  s.toggle();
  s.finishToggle(1);
  assert.equal(s.pending, false);
  assert.match(s.error, /failed/);
  assert.equal(refreshes, 2);
  assert.deepEqual(calls, [['helper', 'open-effects', '--on'], ['helper', 'open-effects', '--off']]);
  assert.equal(s.action.running, undefined);
});

test('a click during hover refresh toggles the refreshed state exactly once', () => {
  const s = setup();
  s.toggle();
  s.toggle();
  assert.equal(s.pending, true);
  assert.equal(s.action.running, undefined);
  s.query.running = false;
  s.finishQuery('passthrough on (all effects bypassed)');
  assert.equal(s.action.command.at(-1), '--off');
  assert.equal(s.pending, true);
  s.finishQuery('passthrough off (effects active)');
  assert.equal(s.pending, false);
  assert.equal(s.error, '');
});

test('failed hover refresh discards the click rather than guessing', () => {
  const s = setup();
  s.toggle();
  s.finishQuery('');
  assert.equal(s.pending, false);
  assert.ok(s.error);
  s.finishQuery('passthrough off (effects active)');
  assert.equal(s.action.running, undefined);
  assert.equal(s.error, '');
  assert.equal(s.available, true);
});
