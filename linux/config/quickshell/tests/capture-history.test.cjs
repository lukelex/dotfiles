const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { test } = require('node:test');
const history = vm.createContext({});
vm.runInContext(fs.readFileSync(require.resolve('../CaptureHistory.js'), 'utf8'), history);

test('screen sources include portal streams but exclude camera devices', () => {
  for (const name of ['xdpw-stream', 'screen.cast', 'Screen Share', 'desktop-capture'])
    assert.ok(history.screenSource({ name }));
  assert.ok(!history.screenSource({ name: 'screencast', properties: { 'device.api': 'v4l2' } }));
  assert.ok(!history.screenSource({ name: 'Video input' }));
});

test('unavailable monitoring is not reported as a capture ending', () => {
  const before = { Camera: ['Browser'] };
  assert.equal(history.changes(before, { Camera: null }, 10).length, 0);
  assert.equal(history.changes(before, before, 10).length, 0);
  assert.equal(history.changes(before, { Camera: [] }, 10)[0].text, 'Camera ended · Browser');
});

test('history is opt-in, expires by age and has a hard size cap', () => {
  const events = Array.from({ length: 150 }, (_, time) => ({ time, text: 'Example' }));
  assert.equal(history.retained(events, 0, 150).length, 0);
  assert.equal(history.retained(events, 1, 86400150).length, 0);
  assert.equal(history.retained(events, 7, 86400150).length, 100);
});
