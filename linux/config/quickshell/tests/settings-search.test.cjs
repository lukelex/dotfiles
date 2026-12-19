const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const { prepare, results } = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsSearch.js'), 'utf8') + '\n({ prepare, results })');
const search = (query, ...args) => results(query, prepare(...args));

test('search resolves shared preference namespaces and display tabs without opening a page', () => {
  const sections = ['monitors', 'bluetooth', 'weather', 'connectivity'].map(key => ({ key, label: key }));
  const fields = [
    { key: 'display.linkBrightness', label: 'Link brightness' },
    { key: 'connectivity.bluetoothBatteryAlerts', label: 'Low-battery alerts' },
    { key: 'clock.hourFormat', label: 'Clock format' },
    { key: 'connectivity.wifiSuggestions', label: 'Wi-Fi suggestions' }
  ];
  for (const [query, section] of [['BRIGHTNESS', 'display'], ['low battery', 'bluetooth'],
    ['clock', 'weather'], ['wifi', 'connectivity'], ['resolution', 'monitors']]) {
    assert.equal(search(query, sections, fields, true)[0].section, section);
  }
});

test('search omits unavailable pages and battery controls on desktops', () => {
  const pages = [{ key: 'power', label: 'Power' }];
  const fields = [{ key: 'lockScreen.showBattery', label: 'Battery' }, { key: 'power.lowThreshold', label: 'Battery' }];
  assert.equal(search('battery', pages, fields, false).length, 0);
  assert.equal(search('battery', pages, fields, true).length, 1);
});
