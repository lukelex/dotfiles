const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync, spawn } = require('node:child_process');
const { test } = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.resolve(__dirname, '../SystemPreferences.qml'), 'utf8');
function load(name, context = {}) {
  const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  return vm.runInNewContext(`(${match[0]})`, context);
}

test('profile requests serialize with edits and reject duplicates in both backends', () => {
  for (const enabled of [true, false]) {
    const state = {
      backend: { enabled, serial: 7 }, settingsChannel: { generation: 0 }, profileId: 0,
      queue: [['patch', '{}']], Qt: { callLater() {} }, preferences: {},
    };
    const profile = load('profile', state);
    if (enabled) {
      assert.equal(profile('preview', 'file:///test.json', '[]'), 0);
      state.settingsChannel.generation = 1;
    }
    assert.equal(profile('preview', 'file:///test.json', '[]'), 8);
    assert.equal(profile('export', 'file:///other.json', '[]'), 0);
    assert.deepEqual(JSON.parse(JSON.stringify(state.queue)), [
      ['patch', '{}'], ['profiles', 'preview', 'file:///test.json', '[]'],
    ]);
  }
});

test('queued patches keep the latest values without crossing sections or explicit actions', () => {
  const queue = [];
  const setMany = load('setMany', { ready: true, queue, Qt: { callLater() {} }, preferences: {} });
  setMany({ 'display.latitude': 5, 'display.longitude': 6 });
  setMany({ 'display.latitude': 0 });
  queue.push(['apply', 'display']);
  setMany({ 'display.latitude': 10 });
  setMany({ 'idle.x11LockSeconds': 900 });
  assert.deepEqual(JSON.parse(JSON.stringify(queue)), [
    ['patch', '{"display.latitude":0,"display.longitude":6}'],
    ['apply', 'display'],
    ['patch', '{"display.latitude":10}'],
    ['patch', '{"idle.x11LockSeconds":900}'],
  ]);
});

test('identical X11 scans preserve the snapshot but reconnects still apply once', () => {
  const snapshot = { devices: [{ id: 7 }], keys: ['sensitivity'], error: '' };
  const preferences = { x11Input: snapshot, ready: true, queue: [], inputReader: { reconnected: false },
    hotplug: { running: false }, runNext() {} };
  const accept = load('acceptInput', { preferences, inputProbe: preferences.inputReader });
  accept(JSON.stringify(snapshot));
  assert.equal(preferences.x11Input, snapshot);
  assert.equal(preferences.queue.length, 0);
  preferences.inputReader.reconnected = true;
  accept(JSON.stringify(snapshot));
  accept(JSON.stringify(snapshot));
  assert.equal(preferences.x11Input, snapshot);
  assert.equal(preferences.queue.length, 1);
  assert.equal(preferences.queue[0][0], 'apply-x11-input');
  preferences.queue = [];
  accept('{"devices": [], "keys": "invalid", "error": ""}');
  assert.ok(preferences.x11Input.error);
  assert.equal(preferences.queue.length, 0);
  accept(JSON.stringify({ devices: [], keys: [], error: '' }));
  assert.equal(preferences.x11Input.error, '');
});

test('failed descriptions preserve applied settings and recovery clears only load errors', () => {
  const preferences = { ready: false, data: {}, errorKeys: [], queue: [], x11: true,
    x11Input: { keys: ['sensitivity'] }, needsApply: load('needsApply') };
  const accept = load('acceptSnapshot', { preferences });
  const snapshot = { fields: [{ key: 'input.repeatRate' }],
    data: { version: 1, display: {}, idle: {}, input: { repeatRate: 35 } } };
  const text = JSON.stringify(snapshot);
  accept(text, false, '');
  assert.deepEqual(preferences.queue.map(command => command.join(' ')), ['apply input', 'apply-x11-input']);
  preferences.queue = [];
  const { data, fields } = preferences;
  snapshot.data.input.repeatRate = 42;
  accept(JSON.stringify(snapshot), true, 'read failed');
  assert.equal(preferences.error, 'read failed');
  for (const bad of ['{', 'null', '{"data":{"version":1},"fields":[]}']) {
    accept(bad, false, '');
    assert.ok(preferences.error);
    assert.equal(preferences.data, data);
    assert.equal(preferences.fields, fields);
  }
  accept(text, false, '');
  assert.equal(preferences.error, '');
  assert.equal(preferences.data, data);
  assert.equal(preferences.queue.length, 0);
  preferences.errorKeys = ['display.latitude'];
  preferences.error = 'Invalid latitude';
  accept(JSON.stringify(snapshot), false, '');
  assert.equal(preferences.error, 'Invalid latitude');
  assert.equal(preferences.data.input.repeatRate, 42);
  assert.deepEqual(preferences.queue.map(command => command.join(' ')), ['apply input', 'apply-x11-input']);
});

test('data-only reads reuse fields only after a validated description', () => {
  const preferences = { ready: false, data: {}, errorKeys: [], queue: [], x11: false,
    needsApply: load('needsApply'), acceptedDescription: 0 };
  const accept = load('acceptSnapshot', { preferences });
  const data = { version: 1, display: {}, idle: {}, input: {} };
  const update = JSON.stringify({ data, reuseFields: true });
  assert.ok(!accept(update, false, ''));
  assert.ok(accept(JSON.stringify({ data, fields: [{ key: 'input.repeatRate' }] }), false, ''));
  const fields = preferences.fields;
  assert.ok(!accept(update, false, ''));
  preferences.acceptedDescription = 3;
  assert.ok(accept(update, false, ''));
  assert.equal(preferences.fields, fields);
  assert.equal(preferences.error, '');
});

test('only night light changes reconfigure Gammastep', () => {
  const needsApply = load('needsApply');
  for (const key of ['brightnessStep', 'lockBrightness', 'osdDurationMs', 'linkBrightness'])
    assert.equal(needsApply('display', {}, { [key]: 1 }), false, key);
  for (const key of ['dayTemperature', 'nightTemperature', 'latitude', 'longitude'])
    assert.equal(needsApply('display', {}, { [key]: 0 }), true, key);
  assert.equal(needsApply('idle', {}, { x11LockSeconds: 600 }), true);
});

const directory = path.resolve(__dirname, '../../system-settings');
const helper = path.join(directory, 'settings.py');
const binary = process.env.QS_TEST_RUST_BACKEND;
const command = binary ? [binary, 'settings'] : ['python3', helper];

function fixture(t, session = 'x11') {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'system-preferences-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const file = path.join(root, 'preferences.json');
  fs.copyFileSync(path.join(directory, 'preferences.json'), file);
  const bin = path.join(root, 'bin');
  fs.mkdirSync(bin);
  for (const command of ['xset', 'hyprctl', 'systemctl', 'gammastep', 'hypridle', 'xautolock', 'u_autolocking']) {
    fs.writeFileSync(path.join(bin, command), `#!/bin/sh\nprintf '%s\\n' '${command}' "$@" >> "$HOME/commands"\nif [ "$2" = show-environment ]; then echo XDG_SESSION_ID=test; fi\n`, { mode: 0o755 });
  }
  const env = { ...process.env, DISPLAY: '', HOME: root, XDG_CACHE_HOME: path.join(root, 'cache'),
    DBUS_SESSION_BUS_ADDRESS: `unix:path=${root}/absent`,
    XDG_RUNTIME_DIR: root, XDG_SESSION_ID: 'test', XDG_SESSION_TYPE: session, DOTFILES_PREFERENCES: file, PATH: `${bin}:/usr/bin:/bin` };
  const run = (...args) => spawnSync(command[0], [command[1], ...args], { env, encoding: 'utf8' });
  const data = () => JSON.parse(fs.readFileSync(file, 'utf8'));
  return { root, file, env, run, data };
}

test('Rust and Python share schema, notification guards and portable serialization', { skip: !binary }, t => {
  const f = fixture(t);
  const python = (...args) => spawnSync('python3', [helper, ...args], { env: f.env, encoding: 'utf8' });
  assert.deepEqual(JSON.parse(f.run('describe').stdout), JSON.parse(python('describe').stdout));
  const app = { key: 'music', appName: 'Music', enabled: false, sound: true };
  for (const patch of [
    { 'notifications.applications': [app, app] }, { 'notifications.dndStartMinutes': 1440 },
    { 'notifications.dndScheduleDays': 0 }, { 'notifications.notificationSoundsMuted': 0 },
    { 'notifications.historyRetentionDays': true }, { 'notifications.badKey': false },
    { 'connectivity.weakThreshold': 90, 'connectivity.recoveryThreshold': 90 },
    { 'power.criticalThreshold': 1, 'power.finalThreshold': 10 },
  ]) {
    for (const run of [python, f.run]) assert.notEqual(run('patch', JSON.stringify(patch)).status, 0);
  }
  const edits = JSON.stringify({ 'wallpaper.folder': f.root + '/My\\ images', 'notifications.applications': [app] });
  assert.equal(f.run('patch', edits).status, 0);
  const saved = fs.readFileSync(f.file, 'utf8');
  assert.equal(python('patch', edits).status, 0);
  assert.equal(fs.readFileSync(f.file, 'utf8'), saved);
});

test('reset values stay independent of user edits and pass backend validation', t => {
  const f = fixture(t);
  assert.equal(f.run('set', 'input.repeatRate', '19').status, 0);
  const { fields } = JSON.parse(f.run('describe').stdout);
  const patch = Object.fromEntries(fields.filter(field => 'resetValue' in field).map(field => [field.key, field.resetValue]));
  assert.equal(patch['input.repeatRate'], 35);
  for (const key of ['display.latitude', 'display.longitude', 'wallpaper.folder', 'weather.city'])
    assert.equal(key in patch, false);
  assert.equal(f.run('patch', JSON.stringify(patch)).status, 0);
  assert.equal(f.data().input.repeatRate, 35);
});

test('named profiles round-trip portable values without saving private fields or applying a preview', t => {
  const f = fixture(t);
  const file = path.join(f.root, 'Work #1.json');
  const url = require('node:url').pathToFileURL(file).href;
  const profile = (action, keys) => spawnSync(binary || 'python3', [binary ? 'settings' : '-B', binary ? 'profiles' : path.join(directory, 'profiles.py'),
    action, url, JSON.stringify(keys || [])], { env: f.env, encoding: 'utf8' });
  const keys = ['audio.volumeStep', 'desktop.hoverPreviews'];
  assert.notEqual(profile('export', ['weather.city']).status, 0);
  assert.equal(profile('export', keys).status, 0);
  assert.notEqual(profile('export', keys).status, 0);
  const saved = JSON.parse(fs.readFileSync(file));
  assert.deepEqual(Object.keys(saved.values), keys);
  assert.equal(f.run('set', 'audio.volumeStep', '18').status, 0);
  assert.deepEqual(JSON.parse(profile('preview').stdout), saved.values);
  for (const values of [{ 'audio.volumeStep': 500 }, { 'wallpaper.folder': '/tmp' }, { 'input.repeatRate': false }]) {
    fs.writeFileSync(file, JSON.stringify({ ...saved, values }));
    assert.notEqual(profile('preview').status, 0);
  }
  assert.equal(f.data().audio.volumeStep, 18);
});

test('a stale section reset rejects the entire batch before writing', t => {
  const f = fixture(t);
  const before = f.data().input;
  const expected = { 'input.repeatDelay': before.repeatDelay, 'input.repeatRate': before.repeatRate };
  const changes = { 'input.repeatDelay': 470, 'input.repeatRate': 20 };
  assert.equal(f.run('set', 'input.repeatRate', '27').status, 0);
  assert.notEqual(f.run('patch', JSON.stringify(changes), JSON.stringify(expected)).status, 0);
  assert.equal(f.data().input.repeatDelay, before.repeatDelay);
  assert.equal(f.data().input.repeatRate, 27);
});

test('undo cannot overwrite an intervening edit or discard changes to other fields', t => {
  const f = fixture(t);
  const change = (before, after) => f.run('patch', JSON.stringify({ 'input.repeatRate': after }),
    JSON.stringify({ 'input.repeatRate': before }));
  assert.equal(change(35, 17).status, 0);
  assert.equal(f.run('set', 'input.repeatDelay', '400').status, 0);
  assert.equal(change(17, 35).status, 0);
  assert.equal(f.data().input.repeatDelay, 400);
  assert.equal(f.run('set', 'input.repeatRate', '26').status, 0);
  assert.notEqual(change(17, 35).status, 0);
  assert.equal(f.data().input.repeatRate, 26);
});

test('preferences are clone-portable and contain no history or transient DND override', t => {
  const f = fixture(t);
  assert.equal(f.run('validate').status, 0);
  const described = JSON.parse(f.run('describe').stdout);
  assert.ok(described.fields.length >= 30);
  assert.equal(described.data.input.repeatRate, 35);
  assert.equal(described.data.notifications.historyRetentionDays, 7);
  assert.ok(!JSON.stringify(described).includes('historyJson'));
  assert.ok(!JSON.stringify(described).includes('dndOverrideUntil'));
});

test('invalid edits are rejected atomically and preserve every existing preference', t => {
  const f = fixture(t);
  const original = fs.readFileSync(f.file, 'utf8');
  for (const [key, value] of [['input.repeatDelay', -1], ['input.repeatRate', 1.5],
    ['idle.x11LockSeconds', 65], ['display.latitude', 91], ['desktop.hoverPreviews', 'true'],
    ['clock.hourFormat', 12], ['weather.units', 'kelvin'], ['notifications.popupDurationSeconds', 3],
    ['notifications.applications', [{ appName: 'Broken' }]], ['input.unknown', true]]) {
    assert.notEqual(f.run('set', key, JSON.stringify(value)).status, 0, key);
    assert.equal(fs.readFileSync(f.file, 'utf8'), original);
  }
  assert.notEqual(f.run('patch', '{"input.repeatRate":20,"input.repeatDelay":-1}').status, 0);
  assert.equal(fs.readFileSync(f.file, 'utf8'), original);
});

test('simultaneous writers merge keys without losing preferences', async t => {
  const f = fixture(t);
  const entries = [['clock.firstDay', 0], ['weather.units', 'imperial'], ['input.repeatRate', 40], ['display.brightnessStep', 10]];
  await Promise.all(entries.map(([key, value], index) => new Promise((resolve, reject) => {
    const [program, prefix] = index % 2 ? command : ['python3', helper];
    const process = spawn(program, [prefix, 'set', key, JSON.stringify(value)], { env: f.env });
    process.on('error', reject);
    process.on('exit', code => code === 0 ? resolve() : reject(new Error(`writer failed: ${code}`)));
  })));
  for (const [key, value] of entries) {
    const [section, name] = key.split('.');
    assert.equal(f.data()[section][name], value);
  }
  assert.equal(f.data().notifications.historyRetentionDays, 7);
});

test('X11 applies repeat preferences and launches its existing idle backend with saved times', t => {
  const f = fixture(t);
  assert.equal(f.run('patch', '{"input.repeatDelay":500,"input.repeatRate":25,"idle.x11LockSeconds":420,"idle.x11ScreenOffSeconds":900}').status, 0);
  assert.equal(f.run('apply', 'input').status, 0);
  assert.equal(f.run('run-idle').status, 0);
  const commands = fs.readFileSync(path.join(f.root, 'commands'), 'utf8');
  assert.match(commands, /xset\nr\nrate\n500\n25/);
  assert.match(commands, /dpms\n900\n0\n0/);
  assert.match(commands, /xautolock\n-time\n7/);
});

test('Keep Awake preserves X11 saver flags and restores server defaults', { skip: !binary, timeout: 10000 }, async t => {
  if (spawnSync('xset', ['-version'], { env: { ...process.env, DISPLAY: '' } }).error?.code === 'ENOENT')
    return t.skip('xset unavailable');
  const f = fixture(t);
  const server = spawn('Xvfb', ['-displayfd', '1', '-noreset', '-nolisten', 'tcp', '-screen', '0', '640x480x24']);
  t.after(() => server.kill());
  try {
    await require('node:events').once(server, 'spawn');
  } catch (error) {
    if (error.code === 'ENOENT') return t.skip('Xvfb unavailable');
    throw error;
  }
  const lines = require('node:readline').createInterface({ input: server.stdout });
  const { value } = await lines[Symbol.asyncIterator]().next();
  assert.match(value, /^\d+$/);
  const env = { ...f.env, DISPLAY: `:${value}`, QS_USE_XSET: '0', LC_ALL: 'C' };
  const run = (program, ...args) => {
    const childEnv = program === 'xset' ? { ...env, PATH: process.env.PATH } : env;
    const result = spawnSync(program, args, { env: childEnv, encoding: 'utf8', timeout: 3000 });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
  };
  const saver = () => run('xset', 'q').match(/Screen Saver:\n[^\n]+\n[^\n]+/)[0];
  const defaults = saver();
  run('xset', 's', '123', '45', 's', 'noblank', 's', 'noexpose');
  const expected = saver().replace('123', '0');
  run(binary, 'helper', 'keep-awake', 'on', '1200');
  assert.equal(saver(), expected);
  run(binary, 'helper', 'keep-awake', 'off', '1200');
  assert.equal(saver(), defaults);
  assert.equal(fs.readFileSync(path.join(f.root, 'commands'), 'utf8'), 'xautolock\n-disable\nxautolock\n-enable\n');
  env.QS_USE_XSET = '1';
  run(binary, 'helper', 'keep-awake', 'on', '1200');
  assert.equal(saver(), defaults);
  assert.match(fs.readFileSync(path.join(f.root, 'commands'), 'utf8'), /xset\ns\noff\n-dpms\n$/);
});

test('Hyprland input and generated idle config use saved values, with disabled timers omitted', t => {
  const f = fixture(t, 'wayland');
  assert.equal(f.run('patch', '{"input.sensitivity":-0.2,"input.tapToClick":false,"idle.dimSeconds":0,"idle.lockSeconds":600,"idle.screenOffSeconds":900}').status, 0);
  const applied = binary ? spawnSync('python3', ['-B', path.join(__dirname, '../backend/tests/hypr_socket.py'),
    binary, 'settings', 'apply', 'input'], { env: f.env, encoding: 'utf8' }) : f.run('apply', 'input');
  assert.equal(applied.status, 0, applied.stderr);
  assert.equal(f.run('run-idle').status, 0);
  const commands = fs.readFileSync(path.join(f.root, 'commands'), 'utf8');
  assert.match(commands, /input:sensitivity\n-0.2/);
  assert.match(commands, /input:touchpad:tap-to-click\nfalse/);
  const config = fs.readFileSync(path.join(f.root, 'cache/dotfiles/settings/hypridle.conf'), 'utf8');
  assert.doesNotMatch(config, /u_backlight dim/);
  assert.match(config, /timeout = 540/);
  assert.match(config, /timeout = 590/);
  assert.match(config, /timeout = 600/);
  assert.match(config, /timeout = 900/);
  if (binary) {
    assert.match(config, /on-timeout = .* helper hypr-dpms off/);
    assert.match(config, /on-resume = .* helper hypr-dpms on/);
    assert.match(config, /after_sleep_cmd = .* helper hypr-dpms on/);
  }
  assert.match(config, /before_sleep_cmd = u_lock-before-sleep/);
  assert.match(config, /inhibit_sleep = 3/);
});

test('night-light startup renders temperature and coordinates from the portable store', t => {
  const f = fixture(t);
  assert.equal(f.run('patch', '{"display.nightTemperature":3200,"display.latitude":-33.9,"display.longitude":151.2}').status, 0);
  assert.equal(f.run('run-night-light').status, 0);
  const config = fs.readFileSync(path.join(f.root, 'cache/dotfiles/settings/gammastep.ini'), 'utf8');
  assert.match(config, /temp-night=3200/);
  assert.match(config, /lat=-33.9/);
  assert.match(config, /lon=151.2/);
});

for (const session of ['x11', 'wayland']) {
  test(`${session} idle apply recovers a stopped owner and clears deferred locks`, t => {
    const f = fixture(t, session);
    assert.equal(f.run('apply', 'idle').status, 0);
    const commands = fs.readFileSync(path.join(f.root, 'commands'), 'utf8');
    assert.match(commands, /u_autolocking\nclear-warning\nsystemctl\n--user\ndaemon-reload/);
    assert.match(commands, /reset-failed\ndotfiles-idle.service/);
    assert.match(commands, /restart\ndotfiles-idle.service/);
    assert.match(commands, /is-active\n--quiet\ndotfiles-idle.service/);
    assert.doesNotMatch(commands, /try-restart|pgrep|pkill/);
  });
}

test('idle apply refuses a lingering manager from another session', t => {
  const f = fixture(t);
  f.env.XDG_SESSION_ID = 'another-session';
  const result = f.run('apply', 'idle');
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /session environment is not initialized/);
  assert.doesNotMatch(fs.readFileSync(path.join(f.root, 'commands'), 'utf8'), /restart/);
});
