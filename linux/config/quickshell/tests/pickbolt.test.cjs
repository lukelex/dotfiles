const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');
const bar = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');

test('TIMER-01: Pickbolt uses the desktop timer, question and launch history stores', () => {
  assert.match(bar, /projects\/pickbolt\/ui\//);
  assert.match(bar, /pickerBackend: preferences.backend/);
  assert.match(bar, /pickerStoragePrefix: "dotfiles\.picker"/);
  assert.match(bar, /pickerHistoryLocation: State.local\("application-picker.conf"\)/);
});

test('Pickbolt receives the focused screen and requested mode after panel handoff', () => {
  const open = bar.match(/function openApplications\(prefix = ""\) \{[^]*?\n  \}/)[0];
  const screen = {};
  const calls = [];
  const picker = { open: (destination, prefix) => calls.push([destination, prefix]) };
  const panel = { screen, prepareOpen: target => target === picker };
  const root = { focusedPanel: () => panel, applicationPicker: picker };
  const launch = vm.runInNewContext(`(${open})`, { root });
  assert.equal(launch(), 'ok');
  assert.equal(launch('clip:'), 'ok');
  assert.deepEqual(calls, [[screen, ''], [screen, 'clip:']]);
  root.applicationPicker = null;
  assert.equal(launch(), 'unavailable');
});
