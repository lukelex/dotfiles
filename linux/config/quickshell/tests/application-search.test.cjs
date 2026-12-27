const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const search = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../ApplicationSearch.js'), 'utf8')
  .replace(/^\.pragma library\s*/, ''), search);
vm.runInContext(fs.readFileSync(path.join(__dirname, '../PickerResults.js'), 'utf8')
  .replace(/^\.pragma library\s*/, ''), search);

test('unified search preserves order within confidence and application tiers', () => {
  const apps = search.catalog(['Firewall', 'Fire', 'Firefox', 'Bonfire'].map(name => entry(name)), []);
  const rows = [{name: 'low', confidence: 'low'}, {name: 'normal'}, {name: 'high', confidence: 'high'}];
  const merged = search.merge(search.results(apps, 'fire'), rows, ' FIRE ');
  assert.deepEqual(Array.from(merged, row => row.name),
    ['Fire', 'high', 'Firefox', 'Firewall', 'normal', 'Bonfire', 'low']);
});

function entry(name, extra = {}) {
  return { id: name.toLowerCase(), name, command: ['test'], keywords: [], actions: [], ...extra };
}

test('search ranks names before metadata and accepts multi-word and fuzzy queries', () => {
  const catalog = search.catalog([
    entry('Firestorm'), entry('Firefox', { genericName: 'Web browser', keywords: ['Mozilla'] }),
    entry('Internet', { keywords: ['fire'] }), entry('Fire'), entry('My Firewall'),
    entry('Code', { id: 'org.example.editor' })
  ], [{ id: 'internet', count: 99 }]);
  const names = query => Array.from(search.results(catalog, query), app => app.name);
  assert.deepEqual(names(' FIRE '), ['Fire', 'Firefox', 'Firestorm', 'My Firewall', 'Internet']);
  assert.deepEqual(names('frfx'), ['Firefox']);
  assert.deepEqual(names('mozilla   browser'), ['Firefox']);
  assert.deepEqual(names('editor'), ['Code']);
  assert.deepEqual(names('fire missing'), []);
});

test('fuzzy words match whole Unicode code points and keep catalog order on ties', () => {
  const catalog = search.catalog([
    // The two characters in the second title contain the two halves of 😀 separately.
    entry('A😀 tool'), entry('A😁🈀 tool'), entry('A😃😀 tool'), entry('A😀 task')
  ], [{ id: 'a😀 tool', count: 2 }]);
  const names = query => Array.from(search.results(catalog, query), app => app.name);
  assert.deepEqual(names('😀t'), ['A😀 tool', 'A😀 task', 'A😃😀 tool']);
  assert.deepEqual(names('😀t tool'), ['A😀 tool', 'A😃😀 tool']);
  assert.deepEqual(names('😀😁'), []);
  assert.deepEqual(names('😀'), ['A😀 tool', 'A😀 task', 'A😃😀 tool']);
});

test('empty search uses at most six available apps, by frequency then recency', () => {
  const entries = Array.from('abcdefgh', name => entry(name));
  assert.equal(search.results(search.catalog(entries, []), '').length, 0);
  const history = Array.from('abcdefghax').reduce(search.record, []);
  const catalog = search.catalog(entries, history);
  assert.deepEqual(Array.from(search.results(catalog, '  '), app => app.id), ['a', 'h', 'g', 'f', 'e', 'd']);
  assert.equal(history.length, 9);
  assert.equal(history[1].count, 2);
});

test('corrupt or oversized local history does not create phantom shelf items', () => {
  for (const text of ['{', '{}', 'null', '[null, {"id":"a","count":-1}]'])
    assert.equal(search.readHistory(text).length, 0);
  const rows = Array.from({ length: 250 }, (_, i) => ({ id: String(i), count: 2 }));
  const history = search.readHistory(JSON.stringify([rows[0], ...rows]));
  assert.equal(history.length, 200);
  assert.equal(history[1].id, '1');
  assert.equal(search.record(history, 'another').length, 200);
});

test('snapshot contains only usable apps and actions, without retaining the native command', () => {
  const app = entry('Example', { actions: [entry('Private'), entry('Missing', { command: [] })] });
  const catalog = search.catalog([entry('Hidden', { noDisplay: true }), entry('Empty', { command: [] }), app], []);
  app.actions[0].name = 'Changed';
  assert.equal(catalog.length, 1);
  assert.equal(catalog[0].actions.length, 1);
  const action = catalog[0].actions[0];
  assert.equal(action.name, 'Private');
  assert.equal(action.id, 'example');
  assert.equal(action.action, 'private');
  assert.equal(action.command, undefined);
});
