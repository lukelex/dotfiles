const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const zones = vm.runInNewContext(fs.readFileSync(require.resolve('../ZoneDisplay.js'), 'utf8')
  + '\n({clock, matches, place, preferredFirst})');
const at = Date.parse('2026-03-29T01:00:00Z') / 1000;
const fixed = seconds => ({ offsets: [[at - 86400, seconds]] });
const utc = fixed(0);

test('TIME-01: opening an editor puts available saved zones first without duplicating the current zone', () => {
  const options = ['UTC', 'Asia/Tokyo', 'Europe/Paris', 'Pacific/Fiji'];
  const ordered = zones.preferredFirst(options, ['Europe/Paris', 'Asia/Tokyo', 'Asia/Tokyo', 'Missing']);
  assert.deepEqual([...ordered], ['Europe/Paris', 'Asia/Tokyo', 'UTC', 'Pacific/Fiji']);
  assert.equal(options[0], 'UTC');
});

test('TIME-01: local clocks cross a DST boundary at the transition instant', () => {
  const zone = { offsets: [[at - 86400, 3600], [at, 7200]] };
  assert.equal(zones.clock(zone, utc, new Date((at - 60) * 1000), false).time, '01:59');
  const after = zones.clock(zone, utc, new Date(at * 1000), true);
  assert.equal(after.time, '3:00 AM');
  assert.equal(after.offset, 'UTC+2');
  assert.equal(after.day, '');
  assert.equal(zones.clock(undefined, utc, new Date(at * 1000), true), null);
  assert.equal(zones.clock(zone, utc, new Date((at + 366 * 86400) * 1000), true), null);
});

test('TIME-01: day changes compare to the system zone, including fractional offsets', () => {
  const instant = new Date(at * 1000);
  const west = fixed(-12600);
  const east = fixed(20700);
  const yesterday = zones.clock(west, east, instant, false);
  assert.equal(yesterday.time, '21:30');
  assert.equal(yesterday.offset, 'UTC−3:30');
  assert.equal(yesterday.day, 'Yesterday');
  const tomorrow = zones.clock(east, west, instant, false);
  assert.equal(tomorrow.day, 'Tomorrow');
  assert.equal(tomorrow.offset, 'UTC+5:45');
});

test('TIME-01: search accepts country, city, accents and IANA names without changing identifiers', () => {
  const zone = 'America/Sao_Paulo';
  const details = { [zone]: { country: 'Brazil' } };
  assert.equal(zones.place(zone, details[zone]), 'Sao Paulo, Brazil');
  for (const term of ['São Paulo', 'braZil', 'america/sao_paulo', 'Sao Pau'])
    assert.deepEqual([...zones.matches(['UTC', zone], details, term)], [zone]);
  assert.equal(zones.matches([zone], details, 'outside').length, 0);
});
