const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const validate = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsInput.js'), 'utf8') + '\nvalidate');

test('idle presets and reset labels describe exact durations', () => {
  const editor = fs.readFileSync(require.resolve('../PreferenceEditor.qml'), 'utf8');
  const format = vm.runInNewContext(`(${editor.match(/function durationLabel\([^]*?\n  \}/)[0]})`);
  assert.deepEqual([0, 1, 30, 60, 90, 600, 3600, 7200].map(format),
    ['Never', '1 second', '30 seconds', '1 minute', '90 seconds', '10 minutes', '1 hour', '2 hours']);
});

test('custom durations accept whole minutes on X11 and preserve zero only where permitted', () => {
  const lock = { key: 'idle.x11LockSeconds', values: [60, 3600] };
  for (const text of ['0', '1.25', '61', '', '1e1']) assert.ok(validate(lock, text, {}, 60));
  assert.equal(validate(lock, '60', {}, 60), '');
  assert.equal(validate({ key: 'idle.dimSeconds', values: [0, 86400] }, '0', {}), '');
});

test('decimal and ordered settings reject malformed input before any write', () => {
  const pointer = { key: 'input.sensitivity', values: [-1, 1] };
  assert.equal(validate(pointer, '-0.55', {}), '');
  for (const text of ['', ' ', 'NaN', '0x1', '1.01']) assert.ok(validate(pointer, text, {}));
  const data = { power: { lowThreshold: 20, criticalThreshold: 14, urgentThreshold: 10, finalThreshold: 5 },
    connectivity: { weakThreshold: 25, recoveryThreshold: 35 } };
  const critical = { key: 'power.criticalThreshold', values: [1, 50] };
  for (const text of ['10', '20', '12.5']) assert.ok(validate(critical, text, data));
  assert.equal(validate(critical, '15', data), '');
  assert.ok(validate({ key: 'connectivity.weakThreshold', values: [1, 90] }, '35', data));
});
