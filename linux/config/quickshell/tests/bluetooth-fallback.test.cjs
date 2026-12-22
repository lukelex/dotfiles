const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const fallback = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../BluetoothFallback.js'), 'utf8'), fallback);
const address = 'AA:BB:CC:DD:EE:FF';
const headset = 'bluez_output.AA_BB_CC_DD_EE_FF.1';
const selected = fallback.changed({ current: 'speaker', before: '' }, headset, 100);
const after = fallback.changed(selected, 'monitor', 500);

test('no fallback unless the departing device was selected and has a policy', () => {
  assert.equal(fallback.plan(undefined, address, selected, [], 501), null);
  assert.equal(fallback.plan({ action: 'pause' }, 'AA:BB:CC:DD:EE:00', selected, [], 501), null);
  assert.equal(fallback.plan({ action: 'mute' }, address, after, [headset], 501), null);
  assert.equal(fallback.plan({ action: 'pause' }, address, after, [], 4000), null);
  assert.equal(fallback.policies('broken')[address], undefined);
});

test('both event orders preserve the previous device and only select available targets', () => {
  for (const history of [selected, after]) {
    const plan = policy => fallback.plan(policy, address, history, ['speaker', 'monitor'], 501);
    assert.equal(plan({ action: 'pause' }).action, 'pause');
    assert.equal(plan({ action: 'mute' }).action, 'mute');
    assert.equal(plan({ action: 'previous' }).name, 'speaker');
    assert.equal(plan({ action: 'output', name: 'monitor' }).name, 'monitor');
    assert.equal(plan({ action: 'output', name: 'missing' }), null);
    assert.equal(plan({ action: 'output', name: headset }), null);
  }
  assert.equal(fallback.plan({ action: 'previous' }, address, selected, ['speaker', 'speaker'], 501), null);
  assert.equal(fallback.changed(selected, '', 502), selected);
  const callMode = fallback.changed(selected, 'bluez_output.AA_BB_CC_DD_EE_FF.2', 503);
  assert.equal(fallback.plan({ action: 'previous' }, address, callMode, ['speaker'], 504).name, 'speaker');
});
