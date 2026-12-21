const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

const script = path.resolve(__dirname, '../scripts/weather');
const source = fs.readFileSync(path.join(__dirname, '../WeatherService.qml'), 'utf8');
const now = Math.floor(Date.now() / 1000); // Freeze the clock while keeping filesystem mtimes comparable.
const weather = [{ id: 800, main: 'Clear', description: 'clear sky', icon: '01n' }];
const current = { cod: 200, name: 'Test City', sys: { country: 'XX' }, timezone: 19800,
  dt: now, main: { temp: 12.5, feels_like: 10, temp_min: 11, temp_max: 14, humidity: 60 },
  wind: { speed: 2.5 }, weather };

function fixture(t, offset = 19800, credentials = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'weather-test-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const dir of ['dotfiles/linux/config/oprefs', 'bin', 'fixtures', 'cache/weather'])
    fs.mkdirSync(path.join(root, dir), { recursive: true });
  fs.writeFileSync(path.join(root, 'dotfiles/linux/variables.env'), '# No credentials in tests\n');
  const oprefs = path.join(root, 'dotfiles/linux/config/oprefs');
  if (!credentials.missingResolver) {
    fs.copyFileSync(path.resolve(__dirname, '../../oprefs/op-run-args.sh'), path.join(oprefs, 'op-run-args.sh'));
    fs.writeFileSync(path.join(oprefs, 'secrets.env'), '# Mock manifest; no real references\n');
  }
  fs.writeFileSync(path.join(root, 'bin/op'), `#!/bin/bash
printf 'resolve\\n' >> "$HOME/resolutions"
[[ $1 == run && $2 == --env-file && $3 == "$HOME/dotfiles/linux/config/oprefs/secrets.env" && $4 == --no-masking && $5 == -- ]] || exit 90
if [[ -f $HOME/resolver-failed ]]; then
  printf 'private-failed-key'; printf 'private-error' >&2; exit 1
fi
export OPEN_WEATHER_API_KEY="$WEATHER_TEST_RESOLVED_KEY"
shift 5
exec "$@"
`, { mode: 0o755 });
  fs.writeFileSync(path.join(root, 'bin/timeout'), `#!/bin/bash
[[ $1 == --kill-after=1s && $2 == 5s ]] || exit 90
exec /usr/bin/timeout "$@"
`, { mode: 0o755 });
  const preferencesPath = path.join(root, 'preferences.json');
  const preferences = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../system-settings/preferences.json'), 'utf8'));
  preferences.weather = { locationMode: 'automatic', city: 'Copenhagen,DK', units: 'metric' };
  fs.writeFileSync(preferencesPath, JSON.stringify(preferences));
  if (credentials.localKey) {
    fs.mkdirSync(path.join(root, 'Dropbox'));
    fs.writeFileSync(path.join(root, 'Dropbox/secrets.env'), `touch "$HOME/legacy-loaded"\nexport OPEN_WEATHER_API_KEY=${credentials.localKey}\n`);
  }
  fs.writeFileSync(path.join(root, 'bin/date'), `#!/bin/bash\nif [[ $1 == +%s ]]; then printf '%s\\n' ${now}; else /usr/bin/date "$@"; fi\n`, { mode: 0o755 });
  fs.writeFileSync(path.join(root, 'bin/curl'), `#!/bin/bash
printf 'request\\n' >> "$HOME/requests"
[[ $* == *--connect-timeout* && $* == *--max-time* ]] || exit 90
if [[ \${!#} != *ipwho.is ]]; then
  [[ $* == *'appid@-'* && $* != *"$WEATHER_TEST_EXPECTED_KEY"* ]] || exit 22
  [[ $(/usr/bin/cat) == "$WEATHER_TEST_EXPECTED_KEY" ]] || exit 22
fi
[[ ! -f $HOME/offline ]] || exit 22
if [[ -f $HOME/malformed ]]; then printf '{"cod":200,"main":{"temp":"bad"}}'; exit; fi
if [[ -f $HOME/multiple ]]; then printf '{}\\n'; fi
if [[ -f $HOME/forecast-offline && \${!#} == */forecast ]]; then exit 22; fi
case "\${!#}" in
  *ipwho.is) /usr/bin/cat "$HOME/fixtures/location.json" ;;
  */weather) /usr/bin/cat "$HOME/fixtures/current.json" ;;
  */forecast) /usr/bin/cat "$HOME/fixtures/forecast.json" ;;
  *) exit 91 ;;
esac
`, { mode: 0o755 });
  const today = new Date((now + offset) * 1000).toISOString().slice(0, 10);
  const midnight = Date.parse(`${today}T00:00:00Z`) / 1000 - offset;
  const list = [];
  for (let day = 0; day < 5; day++) {
    for (const hour of [0, 3, 6, 9, 12, 15, 18, 21]) {
      list.push({ dt: Math.ceil(midnight / 10800) * 10800 + day * 86400 + hour * 3600,
        main: { temp: day + hour, temp_min: day - hour, temp_max: day + hour + 3 }, weather });
    }
  }
  const fixtures = { location: { success: true, city: 'Test City' },
    current: { ...current, timezone: offset }, forecast: { cod: '200', city: { timezone: offset }, list } };
  for (const [name, data] of Object.entries(fixtures))
    fs.writeFileSync(path.join(root, `fixtures/${name}.json`), JSON.stringify(data));
  const run = (...args) => {
    const binary = args[0] === 'snapshot' && process.env.QS_TEST_RUST_BACKEND;
    const result = spawnSync(binary || 'bash', [binary ? 'weather' : script, ...args], {
       env: { ...process.env, HOME: root, XDG_CACHE_HOME: path.join(root, 'cache'), DOTFILES_PREFERENCES: preferencesPath,
        DOTFILES: path.join(root, 'dotfiles'), OPREFS_DIR: oprefs, OP_RUN_BACKEND: 'refs', OP_ENVIRONMENT_ID: '',
        OPEN_WEATHER_API_KEY: credentials.inheritedKey ?? 'weather-test-key',
        WEATHER_TEST_RESOLVED_KEY: credentials.resolvedKey ?? '',
        WEATHER_TEST_EXPECTED_KEY: credentials.expectedKey ?? 'weather-test-key',
        PATH: `${root}/bin:/usr/bin:/bin`, TZ: 'Pacific/Honolulu' }, encoding: 'utf8', timeout: 5000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stderr, '');
    for (const secret of ['private-failed-key', credentials.resolvedKey, credentials.inheritedKey].filter(Boolean)) {
      assert.equal(result.stdout.includes(secret), false);
      for (const file of fs.readdirSync(path.join(root, 'cache/weather')))
        assert.equal(fs.readFileSync(path.join(root, 'cache/weather', file), 'utf8').includes(secret), false);
    }
    assert.equal(fs.existsSync(path.join(root, 'legacy-loaded')), false);
    return args[0] === 'snapshot' ? JSON.parse(result.stdout) : result.stdout.trim();
  };
  const requests = () => fs.readFileSync(path.join(root, 'requests'), 'utf8').trim().split('\n').length;
  return { root, run, requests, midnight, offset };
}

test('service resolves 1Password once for both weather requests and ignores legacy secrets', t => {
  const f = fixture(t, 19800, { inheritedKey: '', localKey: 'legacy-key', resolvedKey: 'weather-op-test-key', expectedKey: 'weather-op-test-key' });
  const result = f.run('snapshot');
  assert.equal(result.available, true);
  assert.equal(result.stale, false);
  assert.equal(result.error, '');
  assert.equal(f.requests(), 3);
  assert.equal(fs.readFileSync(path.join(f.root, 'resolutions'), 'utf8'), 'resolve\n');
});

test('fresh weather caches need no credentials and a forecast-only miss resolves once', t => {
  const credentials = { inheritedKey: '', resolvedKey: 'weather-test-key' };
  const f = fixture(t, 19800, credentials);
  const first = f.run('snapshot');
  const resolutions = path.join(f.root, 'resolutions');
  fs.unlinkSync(resolutions);
  fs.writeFileSync(path.join(f.root, 'resolver-failed'), '');
  const cached = f.run('snapshot');
  assert.equal(cached.stale, false);
  assert.deepEqual(cached.forecast, first.forecast);
  assert.equal(fs.existsSync(resolutions), false);
  assert.equal(f.requests(), 3);
  fs.unlinkSync(path.join(f.root, 'resolver-failed'));
  fs.unlinkSync(path.join(f.root, 'cache/weather/forecast.json'));
  assert.equal(f.run('snapshot').stale, false);
  assert.equal(fs.readFileSync(resolutions, 'utf8'), 'resolve\n');
  assert.equal(f.requests(), 4);
});

test('explicit inherited weather key skips 1Password and legacy secrets', t => {
  const f = fixture(t, 19800, { localKey: 'weather-other-test-key', resolvedKey: 'unused-op-key' });
  assert.equal(f.run('snapshot').stale, false);
  assert.equal(fs.existsSync(path.join(f.root, 'resolutions')), false);
});

for (const missingResolver of [true, false]) {
  test(`${missingResolver ? 'missing' : 'failed'} resolver retains cached weather and ignores legacy secrets`, t => {
    const credentials = { missingResolver, localKey: 'legacy-key' };
    const f = fixture(t, 19800, credentials);
    const previous = f.run('snapshot');
    credentials.inheritedKey = '';
    fs.writeFileSync(path.join(f.root, 'resolver-failed'), '');
    const result = f.run('snapshot', '--refresh');
    assert.equal(result.available, true);
    assert.equal(result.stale, true);
    assert.match(result.error, /API key is not configured/);
    assert.equal(result.temperature, previous.temperature);
    assert.deepEqual(result.forecast, previous.forecast);
    assert.equal(result.updatedAt, previous.updatedAt);
    assert.equal(f.requests(), 4, 'only location refreshes without a key');
    assert.equal(fs.existsSync(path.join(f.root, 'resolutions')), !missingResolver);
    if (!missingResolver)
      assert.equal(fs.readFileSync(path.join(f.root, 'resolutions'), 'utf8'), 'resolve\n');
  });
}

test('missing credentials are explicit and do not send unauthenticated provider requests', t => {
  const f = fixture(t, 19800, { inheritedKey: '' });
  const result = f.run('snapshot');
  assert.equal(result.available, false);
  assert.equal(result.stale, true);
  assert.match(result.error, /API key is not configured/);
  assert.equal(f.requests(), 1, 'only location is requested');
  assert.match(f.run('snapshot').error, /API key is not configured/);
  assert.equal(fs.readFileSync(path.join(f.root, 'resolutions'), 'utf8'), 'resolve\n');
});

test('fixed location avoids IP geolocation and changing units invalidates cached weather', t => {
  const f = fixture(t);
  const preferencesPath = path.join(f.root, 'preferences.json');
  const preferences = JSON.parse(fs.readFileSync(preferencesPath, 'utf8'));
  preferences.weather = { locationMode: 'fixed', city: 'London,GB', units: 'metric' };
  fs.writeFileSync(preferencesPath, JSON.stringify(preferences));
  assert.equal(f.run('snapshot').units, 'metric');
  assert.equal(f.requests(), 2, 'fixed location makes only current and forecast requests');
  const location = path.join(f.root, 'cache/weather/location.json');
  const initial = fs.statSync(location);
  assert.equal(f.run('snapshot').units, 'metric');
  if (process.env.QS_TEST_RUST_BACKEND) {
    assert.equal(fs.statSync(location).ino, initial.ino);
    fs.writeFileSync(location, 'broken');
    assert.equal(f.run('snapshot').location.city, 'London,GB');
    assert.equal(JSON.parse(fs.readFileSync(location)).city, 'London,GB');
  }
  assert.equal(f.requests(), 2, 'unchanged settings reuse cached responses');
  preferences.weather.units = 'imperial';
  fs.writeFileSync(preferencesPath, JSON.stringify(preferences));
  assert.equal(f.run('snapshot').units, 'imperial');
  assert.equal(f.requests(), 4, 'unit change fetches both responses instead of relabelling old values');
  preferences.weather.locationMode = 'automatic';
  fs.writeFileSync(preferencesPath, JSON.stringify(preferences));
  f.run('snapshot');
  assert.equal(f.requests(), 7, 'automatic mode resumes location lookup');
});

for (const offset of [19800, -25200]) {
  test(`snapshot groups all ranges using city offset ${offset}, retaining next three dates`, t => {
    const f = fixture(t, offset);
    const data = f.run('snapshot');
    assert.equal(data.available, true);
    assert.equal(data.loading, false);
    assert.equal(data.stale, false);
    assert.equal(data.error, '');
    assert.equal(data.temperature, 12.5);
    assert.equal(data.conditionCode, 800);
    assert.equal(data.conditionIcon, 'moon');
    assert.equal(data.isDay, false);
    assert.equal(data.timezoneOffset, offset);
    assert.equal(data.forecast.length, 3);
    for (let i = 0; i < 3; i++) {
      assert.equal(data.forecast[i].date,
        new Date((f.midnight + offset + (i + 1) * 86400) * 1000).toISOString().slice(0, 10));
      assert.equal(data.forecast[i].low, i + 1 - 21);
      assert.equal(data.forecast[i].high, i + 1 + 24);
      assert.ok(fs.existsSync(path.join(__dirname, '../../lucide/svg', `${data.forecast[i].icon}.svg`)));
    }
    assert.equal('low' in data, false, 'current observation min/max is not a daily range');
    f.run('snapshot');
    assert.equal(f.requests(), 3, '20-minute cache shares all three requests');
    assert.equal(f.run('details').split('|').length, 9);
    assert.equal(f.run('forecast').split('|').length, 3);
    assert.ok(f.run('icon').length);
    f.run('snapshot', '--refresh');
    assert.equal(f.requests(), 6, 'explicit refresh bypasses a successful fresh cache');
  });
}

for (const failure of ['offline', 'malformed', 'multiple']) {
  test(`${failure} refresh retains successful caches and timestamps, throttles forced retries`, t => {
    const f = fixture(t);
    f.run('snapshot');
    for (const name of ['location', 'current', 'forecast'])
      fs.utimesSync(path.join(f.root, `cache/weather/${name}.json`), now - 1300, now - 1300);
    const before = fs.readFileSync(path.join(f.root, 'cache/weather/current.json'), 'utf8');
    fs.writeFileSync(path.join(f.root, failure), '');
    const data = f.run('snapshot');
    assert.equal(data.available, true);
    assert.equal(data.stale, true);
    assert.ok(data.error);
    assert.equal(data.updatedAt, now - 1300);
    assert.equal(data.forecastUpdatedAt, now - 1300);
    assert.equal(fs.readFileSync(path.join(f.root, 'cache/weather/current.json'), 'utf8'), before);
    f.run('snapshot', '--refresh');
    assert.equal(f.requests(), 6);
    fs.unlinkSync(path.join(f.root, failure));
    for (const name of ['location', 'current', 'forecast'])
      fs.utimesSync(path.join(f.root, `cache/weather/${name}.json.failed`), now - 61, now - 61);
    assert.equal(f.run('snapshot').stale, false);
    assert.equal(f.requests(), 9);
  });
}

test('partial forecast failure retains its older timestamp and ranges while current updates', t => {
  const f = fixture(t);
  const previous = f.run('snapshot');
  fs.utimesSync(path.join(f.root, 'cache/weather/forecast.json'), now - 1300, now - 1300);
  fs.writeFileSync(path.join(f.root, 'forecast-offline'), '');
  const data = f.run('snapshot', '--refresh');
  assert.equal(data.available, true);
  assert.equal(data.stale, true);
  assert.ok(data.updatedAt >= now);
  assert.equal(data.forecastUpdatedAt, now - 1300);
  assert.deepEqual(data.forecast, previous.forecast);
});

test('failed forced refresh can recover after cooldown even when retained cache is fresh', t => {
  const f = fixture(t);
  f.run('snapshot');
  fs.writeFileSync(path.join(f.root, 'offline'), '');
  assert.equal(f.run('snapshot', '--refresh').stale, true);
  fs.unlinkSync(path.join(f.root, 'offline'));
  for (const name of ['location', 'current', 'forecast'])
    fs.utimesSync(path.join(f.root, `cache/weather/${name}.json.failed`), now - 61, now - 61);
  assert.equal(f.run('snapshot').stale, false);
  assert.equal(f.requests(), 9);
});

test('empty and corrupt caches yield explicit unavailable state on failure', t => {
  const f = fixture(t);
  fs.writeFileSync(path.join(f.root, 'offline'), '');
  fs.writeFileSync(path.join(f.root, 'cache/weather/current.json'), '{broken');
  const data = f.run('snapshot');
  assert.equal(data.available, false);
  assert.equal(data.stale, true);
  assert.equal(data.updatedAt, 0);
  assert.equal(data.temperature, null);
  assert.deepEqual(data.forecast, []);
  assert.ok(data.error);
  f.run('snapshot');
  assert.equal(f.requests(), 3);
});

for (const damage of ['missing', 'duplicate', 'irregular']) {
  test(`skips ${damage} slot day, retains complete days and their actual dates`, t => {
    const f = fixture(t);
    const file = path.join(f.root, 'fixtures/forecast.json');
    const data = JSON.parse(fs.readFileSync(file, 'utf8'));
    // Damage tomorrow, leaving the following two days complete. Day four must not fill the gap.
    if (damage === 'missing') data.list.splice(9, 1);
    if (damage === 'duplicate') data.list[9] = data.list[8];
    if (damage === 'irregular') data.list[9].dt += 60;
    fs.writeFileSync(file, JSON.stringify(data));
    const result = f.run('snapshot');
    assert.equal(result.stale, true);
    assert.match(result.error, /Incomplete forecast/);
    assert.deepEqual(result.forecast.map(row => row.date), [2, 3].map(day =>
      new Date((f.midnight + f.offset + day * 86400) * 1000).toISOString().slice(0, 10)));
    assert.equal(result.forecast[0].low, 2 - 21);
  });
}

test('wholly malformed forecast does not replace a good forecast cache', t => {
  const f = fixture(t);
  const previous = f.run('snapshot');
  const cache = path.join(f.root, 'cache/weather/forecast.json');
  const before = fs.readFileSync(cache, 'utf8');
  fs.writeFileSync(path.join(f.root, 'fixtures/forecast.json'), '{"cod":"200","list":[null]}');
  const result = f.run('snapshot', '--refresh');
  assert.equal(result.stale, true);
  assert.deepEqual(result.forecast, previous.forecast);
  assert.equal(fs.readFileSync(cache, 'utf8'), before);
});

test('condition codes and actual day/night select the agreed asset names', t => {
  const f = fixture(t);
  for (const [id, icon, expected] of [[800, '01d', 'sun'], [800, '01n', 'moon'],
    [801, '02d', 'cloud-sun'], [801, '02n', 'cloud-moon'], [802, '03d', 'cloud'],
    [804, '04n', 'cloud'], [500, '10d', 'cloud-rain'], [600, '13n', 'cloud-snow'],
    [741, '50n', 'cloud-fog'], [200, '11d', 'cloud-lightning'], [300, '09n', 'cloud-drizzle']]) {
    fs.writeFileSync(path.join(f.root, 'fixtures/current.json'), JSON.stringify({ ...current,
      weather: [{ ...weather[0], id, icon }] }));
    const forecastPath = path.join(f.root, 'fixtures/forecast.json');
    const daily = JSON.parse(fs.readFileSync(forecastPath, 'utf8'));
    daily.list.forEach(slot => { slot.weather = [{ ...weather[0], id, icon }]; });
    fs.writeFileSync(forecastPath, JSON.stringify(daily));
    const result = f.run('snapshot', '--refresh');
    assert.equal(result.conditionIcon, expected);
    assert.equal(result.forecast[0].icon, expected);
  }
});

test('resident weather refresh forwards force and falls back only when declined', () => {
  for (const accepted of [true, false]) {
    const service = serviceForTest();
    service._action = { run(args, timeout) {
      assert.deepEqual([...args], ['weather', 'snapshot', '--refresh']);
      assert.equal(timeout, 75);
      return accepted;
    } };
    service.refresh(true);
    assert.equal(service._process.running, !accepted);
  }
});

function serviceForTest() {
  const service = { _snapshot: {}, _lastAttempt: 0, _process: { running: false }, loading: false, stale: true };
  service.clock = now * 1000;
  const context = vm.createContext({ service, Date: class extends Date { static now() { return service.clock; } } });
  for (const name of ['refresh', '_accept', '_finish', '_tick', '_refreshDelay']) {
    const match = source.match(new RegExp(`^( +)function ${name}\\([^]*?\\n\\1\\}`, 'm'));
    assert.ok(match);
    service[name] = vm.runInContext(`(${match[0]})`, context);
  }
  return service;
}

test('weather wakes at expiry even when the retry cooldown extends past it', () => {
  const s = serviceForTest();
  s._now = now;
  s._lastAttempt = now - 100;
  s.updatedAt = now - 300;
  s._snapshot = { forecastUpdatedAt: now - 600, locationUpdatedAt: now - 200 };
  assert.equal(s._refreshDelay(), 600000, 'oldest cached component controls expiry');
  s._now += 600;
  assert.equal(s._refreshDelay(), 1, 'expired data wakes immediately');
  s._lastAttempt = s._now - 10;
  assert.equal(s._refreshDelay(), 50000, 'expired data waits for cooldown');
  s.updatedAt = s._now;
  s._snapshot = { forecastUpdatedAt: s._now, locationUpdatedAt: s._now };
  s._lastAttempt = s._now;
  assert.equal(s._refreshDelay(), 1200000, 'fresh snapshots sleep twenty minutes');
  s._snapshot.forecastUpdatedAt = s._now - 1190;
  assert.equal(s._refreshDelay(), 10000, 'the stale label appears before retry is allowed');
  s._now += 10;
  assert.equal(s._refreshDelay(), 50000, 'wait out the remaining cooldown');
  assert.match(source, /interval: service\._refreshDelay\(\)/);
  assert.match(source, /running: service\._lastAttempt > 0 && !service\.loading/);
  assert.match(source, /interval: 1000\s+running: service\.panelVisible/);
});

test('service starts lazily, deduplicates refreshes and enforces retry cooldown even for force', () => {
  const s = serviceForTest();
  assert.equal(s._process.running, false);
  s.refresh();
  assert.equal(s.loading, true);
  assert.equal(s._process.running, true);
  const attempt = s._lastAttempt;
  s.refresh(true);
  assert.equal(s._force, false);
  s.loading = false;
  s._process.running = false;
  s.refresh(true);
  assert.equal(s._process.running, false);
  s._lastAttempt = attempt - 61;
  s.refresh(true);
  assert.equal(s._force, true);
});

test('service accepts one shared snapshot and preserves it after malformed process output', () => {
  const s = serviceForTest();
  s._accept(JSON.stringify({ available: true, stale: false, updatedAt: now,
    temperature: 12, feelsLike: 10, forecast: [] }));
  assert.equal(s._snapshot.temperature, 12);
  assert.equal(s._failed, false);
  s._accept('{"available":true}');
  assert.equal(s._snapshot.temperature, 12);
  assert.equal(s._failed, true);
  assert.ok(s._failure);
  assert.equal(s.loading, false);
});

test('failed, late and superseded weather output never replaces the displayed reading', () => {
  const s = serviceForTest();
  const reading = temperature => JSON.stringify({ available: true, stale: false, updatedAt: now,
    temperature, feelsLike: 10, forecast: [] });
  s._accept(reading(12));
  s.loading = true;
  s._finish(reading(99), true);
  assert.equal(s._snapshot.temperature, 12);
  assert.equal(s._failed, true);
  assert.equal(s.loading, false);
  s._finish(reading(98), false);
  assert.equal(s._snapshot.temperature, 12);
  s.loading = true;
  s.preferencesRefreshPending = true;
  s._lastAttempt = now;
  s._finish(reading(77), false);
  assert.equal(s._snapshot.temperature, 12);
  assert.equal(s._process.running, true);
  assert.equal(s._force, true);
  assert.equal(s.preferencesRefreshPending, false);
  s._finish(reading(24), false);
  assert.equal(s._snapshot.temperature, 24);
  assert.equal(s._failed, false);
});

test('service rejects malformed forecast rows without replacing its good snapshot', () => {
  const s = serviceForTest();
  const row = { date: '2028-02-29', low: 1, high: 5, icon: 'cloud-rain', condition: 'Rain' };
  const data = { available: true, stale: false, updatedAt: now, temperature: 12, feelsLike: 10, forecast: [row] };
  s._accept(JSON.stringify(data));
  assert.equal(s._failed, false);
  const previous = s._snapshot;
  for (const bad of [null, {}, { ...row, date: '2027-02-29' }, { ...row, date: '2028-13-01' },
    { ...row, date: '2028-2-29' }, { ...row, low: null }, { ...row, high: '5' },
    { ...row, low: 10 }, { ...row, icon: '../sun' }, { ...row, condition: '<b>Rain</b>' },
    { ...row, condition: '' }, { ...row, condition: '\nRain' }]) {
    s._accept(JSON.stringify({ ...data, forecast: [bad] }));
    assert.equal(s._failed, true, JSON.stringify(bad));
    assert.equal(s._snapshot, previous);
  }
});

test('expiry refreshes within a timer tick, respects pending work and cooldown, then stops retrying fresh data', () => {
  const s = serviceForTest();
  s._tick();
  assert.equal(s._process.running, false, 'no startup fetch');
  s._lastAttempt = now - 1199;
  s.updatedAt = now - 1190; // Fetch completed nine seconds after the initial attempt.
  s._snapshot = { forecastUpdatedAt: s.updatedAt, locationUpdatedAt: s.updatedAt };
  s.stale = false;
  s.clock += 1000;
  s._tick();
  assert.equal(s._process.running, true, 'periodic attempt can reuse a not-quite-expired cache');
  s.loading = false;
  s._process.running = false;
  s.clock += 30000;
  s.stale = true;
  s._tick();
  assert.equal(s._process.running, false, 'expiry respects the sixty-second cooldown');
  s.clock += 30000;
  s._tick();
  assert.equal(s._process.running, true, 'expiry does not wait another twenty minutes');
  const attempt = s._lastAttempt;
  s.clock += 60000;
  s._tick();
  assert.equal(s._lastAttempt, attempt, 'no competing request while loading');
  s.loading = false;
  s._process.running = false;
  s.updatedAt = s.clock / 1000;
  s._snapshot = { forecastUpdatedAt: s.updatedAt, locationUpdatedAt: s.updatedAt };
  s.stale = true; // An incomplete but freshly fetched forecast must not create a retry loop.
  s.clock += 30000;
  s._tick();
  assert.equal(s._process.running, false);
});
