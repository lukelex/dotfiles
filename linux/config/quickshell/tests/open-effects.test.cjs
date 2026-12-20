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
  for (const name of ['toggle', 'startToggle', 'finishQuery'])
    vm.runInContext(source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0], context);
  return context;
}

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
});
