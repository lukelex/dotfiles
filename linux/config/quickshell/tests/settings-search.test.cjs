const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const { prepare, results } = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsRegistry.js'), 'utf8') + '\n({ prepare, results })');
const search = (query, ...args) => results(query, prepare(...args));

test('TIME-01: saved zone searches open Date & time', () => {
  const { fields } = require('../../system-settings/schema.json');
  for (const role of ['Home', 'Away']) {
    const matches = search(role + ' time zone', [{ key: 'dateTime', label: 'Date & time' }], fields, false);
    assert.ok(matches.some(m => m.section === 'dateTime' && m.key === `dateTime.${role.toLowerCase()}Zone`));
  }
});

test('workspace styles lead to the bar preference and reset to pills', () => {
  const { fields } = require('../../system-settings/schema.json');
  const field = fields.find(f => f.key === 'desktop.workspaceIndicator');
  assert.equal(field.resetValue, 'pills');
  for (const style of [...field.values, 'Application icons']) {
    const matches = search(style, [{ key: 'desktop', label: 'Desktop & bar' }], fields, false);
    assert.ok(matches.some(match => match.key === field.key), style);
  }
});

test('deep links use exact supported destinations rather than fuzzy search', () => {
  const { destination, pages } = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsRegistry.js'), 'utf8')
    + '\n({ destination, pages })');
  const resolve = name => destination(name, pages(false), [
    { key: 'display.nightTemperature', label: 'Night temperature' },
    { key: 'power.lowThreshold', label: 'Low battery' }
  ], false);
  assert.equal(resolve('wifi').section, 'connectivity');
  assert.equal(resolve('gamepads').section, 'gamepads');
  assert.equal(search('joystick', pages(false), [], false)[0].section, 'gamepads');
  assert.equal(resolve('display.nightTemperature').section, 'display');
  assert.equal(resolve('notifications.privacy').key, 'privacy');
  for (const key of ['dispaly', 'power.lowThreshold', 'lockScreen', '__proto__', ''])
    assert.equal(resolve(key), undefined);
});

test('registered groups contain unique fields routed to their own section', () => {
  const registry = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsRegistry.js'), 'utf8')
    + '\n({ pages, fieldGroups, sectionFor })');
  const pages = registry.pages(true);
  assert.equal(new Set(pages.map(p => p.key)).size, pages.length);
  assert.equal(new Set(pages.map(p => p.icon)).size, pages.length);
  assert.ok(!registry.pages(false).some(p => p.key === 'lockScreen'));
  const keys = new Set();
  for (const [section, groups] of Object.entries(registry.fieldGroups())) {
    for (const group of groups) assert.ok(fs.existsSync(require.resolve('../../lucide/svg/' + group.icon + '.svg')));
    for (const key of groups.flatMap(group => group.keys)) {
      assert.equal(registry.sectionFor(key), section);
      assert.ok(!keys.has(key), key);
      keys.add(key);
    }
  }
  for (const page of pages) {
    assert.ok(fs.existsSync(require.resolve('../../lucide/svg/' + page.icon + '.svg')));
    if (page.page) assert.ok(fs.existsSync(require.resolve('../' + page.page + '.qml')));
  }
});

test('common tasks find their owner without indexing incidental prose first', () => {
  const pages = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsRegistry.js'), 'utf8') + '\npages(true)');
  const { fields } = require('../../system-settings/schema.json');
  for (const [query, target] of Object.entries({
    'dark mode': 'card:theme', 'default browser': 'role:Browser', 'trackpad speed': 'input.sensitivity',
    'wifi password': 'connectivity', 'mute notifications': 'delivery', 'turn off screen': 'idle.screenOffSeconds',
    'bluetooth battery': 'connectivity.bluetoothBatteryAlerts', 'user services': 'card:services',
    'default applications': 'defaults', 'startup applications': 'startup', 'VPN': 'vpn'
  })) {
    const [hit] = search(query, pages, fields, true);
    assert.equal(hit.key || hit.section, target, query);
  }
  assert.equal(search('restart', pages, fields, true).some(row => row.key === 'lockScreen.largePrompt'), false);
});

test('IDLE-01: show elapsed time in order, keeping ties and omitting disabled timers', () => {
  const { idleSteps } = vm.runInNewContext(fs.readFileSync(require.resolve('../SettingsRegistry.js'), 'utf8') + '\n({ idleSteps })');
  const fields = require('../../system-settings/schema.json').fields.filter(f => f.key.startsWith('idle.') && f.kind === 'number');
  const values = { 'idle.lockSeconds': 90, 'idle.screenOffSeconds': 90, 'idle.dimSeconds': 0 };
  const steps = idleSteps(fields, { value: key => values[key] });
  assert.deepEqual(Array.from(steps, s => [s.icon, s.seconds]), [['lock', 90], ['monitor-off', 90]]);
});

test('notification app results carry stable keys rather than sorted positions', () => {
  const [hit] = search('mail', [{ key: 'notifications', label: 'Notifications' }], [], false,
    [{ appName: 'Mail', key: 'org.example.mail' }]);
  assert.equal(hit.key, 'app:org.example.mail');
  assert.equal(hit.section, 'notifications');
});

test('a single typo can find a page without adding noise to exact results', () => {
  const pages = [{ key: 'monitors', label: 'Displays' }, { key: 'test', label: 'Displace' }];
  for (const query of ['dispaly', 'disply', 'dissplay', 'displxy'])
    assert.equal(search(query, pages, [], true)[0].section, 'monitors');
  assert.equal(search('display', pages, [], true).length, 1);
  assert.equal(search('dzz', pages, [], true).length, 0);
});

test('settings suggestions keep edits at the ends and across the middle of a query', () => {
  const entries = [{terms: 'prefixabcdefghsuffix', result: 'target'}];
  for (const query of ['xbcdefgh', 'abcdefgx', 'abcdfgh', 'abcdeefgh', 'abcedfgh', 'abcdfegh'])
    assert.equal(results(query, entries)[0], 'target', query);
  assert.equal(results('xbcdefgx', entries).length, 0);
  assert.equal(results('abcedfgh', entries, false).length, 0);
});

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

test('everyday search terms resolve to the supported editor or notification disclosure', () => {
  const pages = ['idle', 'input', 'notifications'].map(key => ({ key, label: key }));
  const fields = [
    { key: 'idle.x11ScreenOffSeconds', label: 'Screen off after' },
    { key: 'input.sensitivity', label: 'Pointer sensitivity' }
  ];
  for (const [term, key] of [['mouse speed', 'input.sensitivity'], ['sleep', 'idle.x11ScreenOffSeconds'],
    ['screen timeout', 'idle.x11ScreenOffSeconds'], ['history', 'privacy'], ['quiet hours', 'quietHours']])
    assert.equal(search(term, pages, fields, true)[0].key, key);
  assert.equal(search('mouse speed', pages, [], true).length, 0);
});
