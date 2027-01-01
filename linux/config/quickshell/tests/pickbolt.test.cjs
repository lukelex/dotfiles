const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');
const bar = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');

test('Super+D opens then dismisses the picker through the shortcut socket', () => {
  const method = bar.match(/write\(root\.(\w+)\(\) \+ "\\n"\)/)[1];
  const picker = { host: { visible: false }, requestClose() { this.host.visible = false; } };
  const root = { applicationPicker: picker, openApplications() {
    picker.host.visible = true;
    return 'ok';
  } };
  if (method === 'toggleApplications') {
    const toggle = bar.match(/function toggleApplications\(\) \{[^]*?\n  \}/)[0];
    root.toggleApplications = vm.runInNewContext(`(${toggle})`, { root });
  }
  for (const visible of [true, false]) {
    assert.equal(root[method](), 'ok');
    assert.equal(picker.host.visible, visible);
  }
});

test('TIMER-01: Pickbolt uses the desktop timer, question and launch history stores', () => {
  assert.match(bar, /\/\.local\/opt\/pickbolt\/ui\//);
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
