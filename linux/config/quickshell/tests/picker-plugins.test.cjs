const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

function script(name) {
  const context = vm.createContext({});
  const source = fs.readFileSync(path.join(__dirname, '../plugins', name + '.js'), 'utf8');
  vm.runInContext(source.replace(/^\.pragma library\s*/, ''), context);
  return context;
}

test('unit scales, offsets and incompatible quantities', () => {
  const { convert } = script('Conversions');
  for (const [query, answer] of [
    ['12in to ft', '1 ft'], ['1.5 km to meters', '1500 m'], ['-40 °F in C', '-40 °C'],
    ['32F to c', '0 °C'], ['0 c -> k', '273.15 K'], ['2 lb to oz', '32 oz'],
    ['1 GiB to MiB', '1024 MiB'], ['1 GB to MB', '1000 MB'], ['1 hour in seconds', '3600 s'],
    ['10 m/s to km/h', '36 km/h'], ['1 gal to cups', '16 cup'],
  ]) assert.equal(convert(query).value, answer, query);
  for (const query of ['1 m to g', '1e999 kg to kg', '1 foo to cm']) assert.ok(convert(query).error);
  assert.equal(convert('1 km to').value, undefined);
});

test('relative alarms use elapsed seconds and absolute alarms use local calendar dates', () => {
  const { parse } = script('Alarms');
  const now = new Date(2026, 11, 31, 14).getTime();
  assert.equal(parse('1h30m 5s', false, now).delay, 5405000);
  assert.equal(parse('in 2 hours check build', true, now).label, 'check build');
  assert.equal(parse('at 5:30pm call', true, now).due, new Date(2026, 11, 31, 17, 30).getTime());
  assert.equal(parse('tomorrow 12am 🥂', true, now).due, new Date(2027, 0, 1).getTime());
  assert.equal(parse('08:00 coffee', true, now).due, new Date(2027, 0, 1, 8).getTime());
  assert.ok(parse('today 13:00 late', true, now).error);
  for (const query of ['0s', '1month', '-5m', 'in 1h', 'at 30:90 nope', 'tomorrow 8am'])
    assert.equal(parse(query, true, now), null, query);
});

const helper = path.resolve(__dirname, '../scripts/picker-data.py');
test('Zeal discovers local keywords and searches only the selected docset', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-zeal-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const env = { ...process.env, XDG_CONFIG_HOME: home, XDG_DATA_HOME: home };
  execFileSync('python3', ['-B', '-c', `
import pathlib, plistlib, sqlite3
for key, names in [('Ruby', ['Array.at', 'Array', 'Array', 'to_array', 'Array.%']),
                   ('JS', ['ArrayBuffer', 'Array.prototype.flatMap', 'Array.prototype.map']),
                   ('Test', ['Array.map!', 'Array.empty?', 'Array.map', 'ActiveRecord::FinderMethods.find_by'])]:
  root = pathlib.Path('Zeal/Zeal/docsets', key + '.docset', 'Contents')
  (root / 'Resources').mkdir(parents=True)
  (root / 'Info.plist').write_bytes(plistlib.dumps({'DocSetPlatformFamily': key}))
  db = sqlite3.connect(root / 'Resources/docSet.dsidx')
  db.execute('CREATE TABLE searchIndex(name TEXT)')
  db.executemany('INSERT INTO searchIndex VALUES (?)', [(n,) for n in names])
  db.commit()
  db.close()
`], { cwd: home });
  const run = (mode, query) => JSON.parse(execFileSync('python3',
    ['-B', path.join(path.dirname(helper), 'picker-zeal.py'), mode], { env, input: JSON.stringify(query) }));
  assert.deepEqual(run('keywords'), ['js', 'ruby', 'test']);
  assert.deepEqual(run('zeal', ['ruby', 'array']), ['Array', 'Array.%', 'Array.at', 'to_array']);
  assert.deepEqual(run('zeal', ['ruby', '%']), ['Array.%']);
  assert.deepEqual(run('zeal', ['ruby', '_']), ['to_array']);
  for (const term of ['arr mp', 'arrmp', 'ARR.map', 'Array#map', 'Array::map'])
    assert.equal(run('zeal', ['test', term])[0], 'Array.map');
  assert.deepEqual(run('zeal', ['test', 'arr mp!']), ['Array.map!']);
  assert.equal(run('zeal', ['js', 'arr map'])[0], 'Array.prototype.map');
  assert.equal(run('zeal', ['test', 'ar find_by'])[0], 'ActiveRecord::FinderMethods.find_by');
});

test('Unicode names, hexadecimal codepoints and invalid scalars', () => {
  const search = text => JSON.parse(execFileSync('python3', ['-B', helper, 'unicode'], { input: JSON.stringify(text) }));
  for (const [query, glyph] of [['right arrow', '→'], ['not equal', '≠'], ['em dash', '—'],
    ['u+2192', '→'], ['2260', '≠'], ['0x1F680', '🚀']])
    assert.equal(search(query)[0].glyph, glyph);
  for (const query of ['U+D800', 'U+110000']) assert.deepEqual(search(query), []);
});

test('wallpaper catalog and selection preserve nested paths on X11 and Wayland', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-wall-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const settings = path.resolve(__dirname, '../../system-settings');
  const prefs = JSON.parse(fs.readFileSync(path.join(settings, 'preferences.json')));
  prefs.wallpaper.folder = '~/Pictures';
  const env = { ...process.env, HOME: home, XDG_DATA_HOME: home, DOTFILES_PREFERENCES: path.join(home, 'prefs.json') };
  fs.writeFileSync(env.DOTFILES_PREFERENCES, JSON.stringify(prefs));
  const album = path.join(home, 'Pictures', 'Day trips');
  fs.mkdirSync(album, { recursive: true });
  fs.writeFileSync(path.join(album, '山 #1.JPG'), 'image');
  fs.writeFileSync(path.join(album, 'notes.txt'), 'ignored');
  const studio = process.env.QS_TEST_WALLPAPER || path.resolve(__dirname, '../backend/target/release/qs-wallpaper');
  const rows = JSON.parse(execFileSync(studio, ['catalog'], { env }));
  assert.deepEqual(rows.map(row => [row.name, row.detail]), [['山 #1.JPG', 'Day trips']]);
  for (const [session, tool] of [['x11', 'xwallpaper'], ['wayland', 'awww']]) {
    fs.writeFileSync(path.join(home, tool), '#!/bin/sh\necho "$0" > "$HOME/called"\n', { mode: 0o700 });
    execFileSync(studio, ['choose', rows[0].thumbnail],
      { env: { ...env, PATH: home, XDG_SESSION_TYPE: session } });
    assert.equal(fs.readFileSync(path.join(home, 'called'), 'utf8').trim(), path.join(home, tool));
    assert.equal(fs.readFileSync(path.join(home, 'wallpaper.png'), 'utf8'), 'image');
  }
});

test('clipboard restores text, images and file selections with launcher fallback', () => {
  execFileSync('python3', ['-B', '-m', 'unittest', 'test_picker_clipboard'], { cwd: __dirname });
});

test('AI session isolation, sources, cleanup and external handoff', () => {
  execFileSync('python3', ['-B', '-m', 'unittest', 'test_picker_ai'], { cwd: __dirname });
});

test('time zones handle days, seasonal offsets, and ambiguous or missing times', () => {
  execFileSync('python3', ['-B', '-c', `
import datetime as dt, runpy, sys
convert = runpy.run_path(sys.argv[1])["time_zones"]
def at(text, month, day):
  return convert(text, dt.datetime(2026, month, day, 12, tzinfo=dt.UTC))
assert at('3pm london', 7, 5)[0]['name'].endswith('14:00 UTC')
assert at('3pm london', 12, 5)[0]['name'].endswith('15:00 UTC')
assert at('23:30 UTC to Tokyo', 12, 31)[0]['name'] == '2027-01-01 08:30 JST'
assert at('new york', 7, 5)[0]['name'].endswith('08:00 EDT')
assert not at('unknown place', 7, 5)
for month, day in [(3, 29), (10, 25)]:
  try: at('01:30 London', month, day)
  except ValueError: pass
  else: raise AssertionError("Invalid or ambiguous wall time")
`, helper], { env: { ...process.env, TZ: 'UTC' } });
});

test('GTK emoji data preserves joined sequences and neutral skin tones', () => {
  const data = JSON.parse(execFileSync('/usr/bin/python3', ['-B', helper, 'emoji'], {
    env: { ...process.env, DISPLAY: '', WAYLAND_DISPLAY: '' },
  }));
  assert.ok(data.length > 1000);
  for (const glyph of ['🚀', '👍', '👩‍💻', '❤️']) assert.ok(data.some(row => row[0] === glyph), glyph);
});

const qml = '/usr/lib/qt6/bin/qml';
test('AI history retains the latest mode, trims, pauses and clears across restarts', { skip: !fs.existsSync(qml) }, t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-history-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, 'history.qml');
  function run(action) {
    fs.writeFileSync(file, `import QtQml
import "file://${path.resolve(__dirname, '..')}"
AiHistory {
  id: store
  Component.onCompleted: Qt.callLater(function() {
    if (!store.available) return Qt.exit(2)
    ${action}
    Qt.exit(store.error ? 3 : 0)
  })
}`);
    execFileSync(qml, [file], { timeout: 5000, env: { ...process.env, HOME: dir, XDG_DATA_HOME: dir,
      QML_DISABLE_DISK_CACHE: '1', QT_QPA_PLATFORM: 'offscreen' } });
  }
  run(`if (!store.remember || store.limit !== 100) return Qt.exit(4)
    for (let i = 0; i < 12; i++) store.record("it's ☕ " + i, "ai:")
    store.record("it's ☕ 4", "ask:")
    if (store.entries.length !== 12) return Qt.exit(5)
    store.configure(false, 10)
    store.record("private", "ai:")`);
  run(`if (store.remember || store.limit !== 10 || store.entries.length !== 10
        || store.entries[0].question !== "it's ☕ 4" || store.entries[0].prefix !== "ask:"
        || store.entries[1].question !== "it's ☕ 11") return Qt.exit(6)
    store.clear()
    store.configure(true, 100)`);
  run('if (!store.remember || store.entries.length) return Qt.exit(7)');
});

test('alarms persist across engines and fire once in isolated local storage', { skip: !fs.existsSync(qml) }, t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, HOME: dir, XDG_DATA_HOME: dir, XDG_STATE_HOME: path.join(dir, 'state #1'),
    QT_FORCE_STDERR_LOGGING: '1', QT_QPA_PLATFORM: 'offscreen' };
  const file = path.join(dir, 'alarms.qml');
  function run(action) {
    fs.writeFileSync(file, `import QtQml
import "file://${path.resolve(__dirname, '..')}"
import "file://${path.resolve(__dirname, '../StatePaths.js')}" as StatePaths
PickerAlarms {
  id: store
  onFailure: Qt.exit(2)
  property int starts: 0
  onTimerStarted: (label, durationMs) => {
    if (label !== "tea ☕" || durationMs !== 10000 || store.pending.length !== 2) return Qt.exit(9)
    ++store.starts
  }
  onExpired: (kind, label, durationMs) => Qt.exit(kind === "timer" && label === "tea ☕"
    && durationMs === 10000 && !store.pending.length ? 0 : 3)
  Component.onCompleted: Qt.callLater(function() {
    if (!store.ready || !decodeURI(StatePaths.local("x.conf")).endsWith("state %231/dotfiles/x.conf"))
      return Qt.exit(4)
    ${action}
  })
}`);
    execFileSync(qml, [file], { env: { ...env, QML_DISABLE_DISK_CACHE: '1' }, timeout: 5000 });
  }
  run(`store.schedule("rem", {delay: 60000, label: "it's 你好"})
    store.schedule("timer", {delay: 10000, label: "tea ☕"})
    Qt.exit(store.pending.length === 2 && store.starts === 1 ? 0 : 5)`);
  run(`if (store.starts || store.pending.length !== 2 || store.pending[1].label !== "it's 你好") return Qt.exit(6)
    store.cancel(store.pending[1].id)
    store.database.transaction(tx => tx.executeSql("UPDATE alarms SET due = 1"))
    Qt.quit()`);
  run('if (store.pending.length !== 1) Qt.exit(7)');
  run('Qt.exit(store.pending.length ? 8 : 0)');
});
