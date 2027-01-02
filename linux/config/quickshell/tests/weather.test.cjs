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
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'weather-test-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const prefs = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../system-settings/preferences.json')));
  prefs.weather = { locationMode: 'automatic', city: 'London,GB', units: 'metric' };
  const offset = 19800;
  const today = Math.floor((now + offset) / 86400) * 86400 - offset;
  const data = { utc_offset_seconds: offset,
    hourly: { time: Array.from({ length: 25 }, (_, i) => today + i * 3600),
      precipitation_probability: Array(25).fill(0) },
    current: { time: now, weather_code: 0, is_day: 0, temperature_2m: 12.5, apparent_temperature: 10,
      relative_humidity_2m: 60, wind_speed_10m: 2.5 },
    daily: { time: [0, 1, 2, 3].map(i => today + i * 86400), weather_code: [0, 1, 61, 95],
      temperature_2m_min: [2, 3, 4, 5], temperature_2m_max: [8, 9, 10, 11],
      precipitation_probability_max: [20, 0, 65, 100],
      sunrise: [today + 21600], sunset: [today + 64800] } };
  data.hourly.precipitation_probability[24] = 35;
  fs.writeFileSync(path.join(root, 'curl'), `#!/bin/sh
echo "$*" >> "$HOME/log"
if [ -f "$HOME/failure" ]; then
  case "$(/bin/cat "$HOME/failure")" in
    offline) exit 6 ;;
    unknown) echo '{"generationtime_ms":0.1}' ;;
    automatic) echo '{"success":false}' ;;
  esac
  exit 0
fi
case "$*" in
  *ipwho.is) echo '{"success":true,"latitude":10,"longitude":20,"city":"Test","country_code":"XX"}' ;;
  *geocoding-api.open-meteo.com/v1/search) echo '{"results":[{"name":"London","country_code":"GB","latitude":51,"longitude":0}]}' ;;
  *api.open-meteo.com/v1/forecast) /bin/cat "$HOME/data" ;;
  *) exit 1 ;;
esac\n`, { mode: 0o700 });
  const cache = path.join(root, 'weather');
  function run(...args) {
    fs.writeFileSync(path.join(root, 'data'), JSON.stringify(data));
    fs.writeFileSync(path.join(root, 'prefs'), JSON.stringify(prefs));
    const binary = process.env.QS_TEST_RUST_BACKEND;
    const result = spawnSync(binary || script, [...(binary ? ['weather'] : []), 'snapshot', ...args], {
      encoding: 'utf8', env: { HOME: root, XDG_CACHE_HOME: root, PATH: `${root}:/usr/bin:/bin`,
        DOTFILES_PREFERENCES: path.join(root, 'prefs'), QS_TEST_SETTINGS: process.env.QS_TEST_SETTINGS }
    });
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  }
  return { run, data, cache, prefs, fail: reason => fs.writeFileSync(path.join(root, 'failure'), reason),
    log: () => fs.readFileSync(path.join(root, 'log'), 'utf8') };
}

for (const [failure, mode, expected] of [['offline', 'fixed', 'unavailable'],
  ['unknown', 'fixed', 'cityNotFound'], ['automatic', 'automatic', 'automaticLocation']]) {
  test(`location failure ${failure} survives cooldown without attempting a forecast`, t => {
    const f = fixture(t);
    f.prefs.weather.locationMode = mode;
    f.fail(failure);
    assert.equal(f.run().failure, expected);
    assert.equal(f.run('--refresh').failure, expected);
    assert.equal(f.log().trim().split('\n').length, 1);
  });
}

test('automatic location uses one keyless forecast request and shares a private cache', t => {
  const f = fixture(t);
  const result = f.run();
  assert.equal(result.stale, false);
  assert.equal(result.conditionIcon, 'moon');
  assert.equal(result.locationMode, 'automatic');
  assert.equal(result.temperature, 12.5);
  assert.deepEqual([result.low, result.high], [2, 8]);
  assert.equal(result.precipitationProbability, 35);
  assert.equal(result.precipitationHour, 23);
  assert.equal(result.precipitationUntil, f.data.hourly.time[24]);
  assert.match(f.log(), /hourly=precipitation_probability/);
  assert.deepEqual(result.forecast.map(r => r.precipitationProbability), [0, 65, 100]);
  assert.match(f.log(), /precipitation_probability_max/);
  assert.deepEqual(result.forecast.map(r => r.icon), ['cloud-sun', 'cloud-rain', 'cloud-lightning']);
  assert.equal(result.forecast[0].date, new Date((f.data.daily.time[1] + 19800) * 1000).toISOString().slice(0, 10));
  const file = path.join(f.cache, 'current.json');
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  assert.equal(JSON.parse(fs.readFileSync(file)).sys.sunset, f.data.daily.sunset[0]);
  f.run();
  assert.equal(f.log().trim().split('\n').length, 2);
  assert.match(f.log(), /latitude=10&longitude=20.*wind_speed_unit=ms/);
  assert.doesNotMatch(f.log(), /appid|apikey/);
  fs.writeFileSync(file, '{broken');
  assert.equal(f.run().available, true);
  assert.equal(f.log().trim().split('\n').length, 3);
});

test('missing or invalid precipitation never becomes zero or hides other readings', t => {
  const f = fixture(t);
  f.data.daily.precipitation_probability_max = [10, null, -1, 101];
  delete f.data.hourly;
  const result = f.run();
  assert.equal(result.stale, false);
  assert.equal(result.precipitationProbability, null);
  assert.deepEqual(result.forecast.map(r => r.precipitationProbability), [null, null, null]);
});

test('a cached forecast after local midnight uses the new day’s range', t => {
  const f = fixture(t);
  f.run();
  const file = path.join(f.cache, 'current.json');
  const cache = JSON.parse(fs.readFileSync(file));
  cache.hourly.precipitation_probability.fill(0);
  for (const day of cache.forecast)
    day.date = new Date(Date.parse(day.date) - 86400000).toISOString().slice(0, 10);
  fs.writeFileSync(file, JSON.stringify(cache));
  const result = f.run();
  assert.deepEqual([result.low, result.high], [3, 9]);
  assert.equal(result.precipitationProbability, 0);
  assert.equal(result.forecast.length, 2);
});

test('fixed city uses country-filtered geocoding without IP lookup and respects unit changes', t => {
  const f = fixture(t);
  f.prefs.weather.locationMode = 'fixed';
  const london = f.run();
  assert.equal(london.city, 'London');
  assert.equal(london.locationMode, 'fixed');
  f.prefs.weather.units = 'imperial';
  assert.equal(f.run().units, 'imperial');
  assert.match(f.log(), /name=London.*countryCode=GB/);
  assert.match(f.log(), /latitude=51&longitude=0.*temperature_unit=fahrenheit&wind_speed_unit=mph/);
  assert.doesNotMatch(f.log(), /ipwho/);
});

test('invalid daily ranges retain the last good reading through cooldown and retry', t => {
  const f = fixture(t);
  const initial = f.run();
  f.data.daily.temperature_2m_min[2] = 99;
  f.data.current.temperature_2m = 25;
  const failed = f.run('--refresh');
  assert.equal(failed.stale, true);
  assert.equal(failed.temperature, initial.temperature);
  assert.deepEqual(failed.forecast, initial.forecast);
  f.data.daily.temperature_2m_min[2] = 1;
  assert.equal(f.run().stale, true);
  fs.utimesSync(path.join(f.cache, 'current.json.failed'), now - 61, now - 61);
  assert.equal(f.run().temperature, 25);
});

test('unknown conditions on cold start report unavailable instead of invented weather', t => {
  const f = fixture(t);
  f.data.current.weather_code = 999;
  const result = f.run();
  assert.equal(result.available, false);
  assert.equal(result.failure, 'provider');
  assert.equal(result.stale, true);
  assert.equal(result.temperature, null);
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

test('the peak hour ending triggers a cache read before the next network refresh', () => {
  const s = serviceForTest();
  s.stale = false;
  s._now = now;
  s.updatedAt = s._lastAttempt = now - 100;
  s._snapshot = { forecastUpdatedAt: s.updatedAt, locationUpdatedAt: s.updatedAt, precipitationUntil: now + 90 };
  assert.equal(s._refreshDelay(), 90000);
  s.clock += 90000;
  s._tick();
  assert.equal(s._process.running, true);
  assert.equal(s._force, false);
});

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
