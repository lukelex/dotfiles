const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');

const source = fs.readFileSync(path.join(__dirname, '../NotificationCenter.qml'), 'utf8') + '\n' + fs.readFileSync(path.join(__dirname, '../PinnableCenter.qml'), 'utf8');

function loadFunction(name, globals = {}) {
  const match = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`));
  assert.ok(match, `Missing QML function ${name}`);
  return vm.runInNewContext(`(${match[0]})`, globals);
}

test('history periods use local calendar boundaries, including the previous month', () => {
  const period = loadFunction('historyPeriod');
  const midnight = new Date(2026, 0, 1).getTime();
  assert.equal(period(midnight / 1000, midnight), 'Today');
  assert.equal(period(midnight / 1000 - 1, midnight), 'Yesterday');
  const previous = new Date(2025, 11, 31).getTime() / 1000;
  assert.equal(period(previous, midnight), 'Yesterday');
  assert.equal(period(previous - 1, midnight), 'Earlier');
});

test('model reconciliation preserves surviving rows on removal and arrival', () => {
  const rows = [1, 2, 3].map(id => ({ notification: { id } }));
  const first = rows[0];
  const last = rows[2];
  const model = {
    get count() { return rows.length; },
    get: index => rows[index],
    insert: (index, value) => rows.splice(index, 0, value),
    remove: (index, count) => rows.splice(index, count),
    move: (from, to, count) => rows.splice(to, 0, ...rows.splice(from, count)),
    setProperty: (index, role, value) => { rows[index][role] = value; },
  };
  const reconcile = loadFunction('reconcileModel');
  reconcile(model, [{ id: 1 }, { id: 3 }], 'notification', 'id');
  assert.equal(rows[0], first);
  assert.equal(rows[1], last);
  reconcile(model, [{ id: 4 }, { id: 1 }, { id: 3 }], 'notification', 'id');
  assert.equal(rows[1], first);
  assert.equal(rows[2], last);
  assert.deepEqual(rows.map(row => row.notification.id), [4, 1, 3]);
});

test('group snapshots skip moved survivors but refresh same-ID actions and member order', () => {
  const first = { id: 1, actions: ['old'] };
  const second = { id: 2 };
  const third = { id: 3 };
  const before = [{ key: 'a', records: [first] }, { key: 'b', records: [second, third] }];
  const rows = before.slice();
  const writes = [];
  const moves = [];
  const model = {
    get count() { return rows.length; },
    insert: (index, row) => rows.splice(index, 0, row.historyGroup),
    remove: (index, count) => rows.splice(index, count),
    move(from, to, count) {
      moves.push([from, to]);
      rows.splice(to, 0, ...rows.splice(from, count));
    },
    setProperty(index, role, value) { writes.push(value.key); rows[index] = value; },
  };
  const reconcile = loadFunction('reconcileModel');
  const after = [{ key: 'c', records: [{ id: 4 }] }, { key: 'b', records: [second, third] },
    { key: 'a', records: [{ id: 1, actions: ['new'] }] }];
  reconcile(model, after, 'historyGroup', 'key', before);
  assert.deepEqual(writes, ['a']);
  assert.equal(rows[1], before[1]);
  assert.deepEqual(rows[2].records[0].actions, ['new']);
  const reordered = after.slice();
  reordered[1] = { key: 'b', records: [third, second] };
  reconcile(model, reordered, 'historyGroup', 'key', after);
  assert.deepEqual(writes, ['a', 'b']);
  moves.length = 0;
  reconcile(model, reordered.slice(2), 'historyGroup', 'key', reordered);
  assert.deepEqual(moves, []);
  assert.deepEqual(rows, [reordered[2]]);
});

test('surviving notification keeps its viewport offset after a removal', () => {
  const historyView = { originY: 0, contentY: 450, contentHeight: 1000, height: 400 };
  const popup = {
    readingAnchor: { id: 2, offset: 84 },
    readingEntries: () => [{ id: 2, y: 445 }],
  };
  loadFunction('restoreReadingPosition', { popup, historyView })();
  assert.equal(historyView.contentY, 361);
  assert.equal(445 - historyView.contentY, 84);
});

test('scroll clamps at the shortened bottom and respects user scrolling', () => {
  const historyView = { originY: 0, contentY: 450, contentHeight: 700, height: 400 };
  const popup = {
    readingAnchor: { id: 2, offset: 84 },
    readingEntries: () => [{ id: 2, y: 600 }],
  };
  const restore = loadFunction('restoreReadingPosition', { popup, historyView });
  restore();
  assert.equal(historyView.contentY, 300);
  historyView.originY = -80;
  restore();
  assert.equal(historyView.contentY, 220);
  historyView.originY = 0;
  historyView.contentHeight = 200;
  restore();
  assert.equal(historyView.contentY, 0);
  popup.readingAnchor = null;
  historyView.contentY = 50;
  restore();
  assert.equal(historyView.contentY, 50);
});

test('Clear all fades each notification group parent with card dismissal timing', () => {
  assert.match(source, /function startClearAllDismiss\(\) \{\s*clearAllDismissAnimation\.start\(\)/);
  assert.match(source, /OpacityAnimator \{\s*id: clearAllDismissAnimation\s*target: notificationGroup\s*to: 0\s*duration: popup.reducedMotion \? 0 : 200\s*easing\.type: Easing\.OutCubic/);
  assert.match(source, /function startClearAllDismissals\(\)[^]*?group\.startClearAllDismiss\(\)/);
  assert.match(source, /popup\.startClearAllDismissals\(\)\s*clearAllAnimation\.start\(\)/);
});

test('group dismissal captures membership before a later arrival', () => {
  const popup = { groupDismissRecords: [] };
  const groupDismissTimer = { restart() {} };
  const queue = loadFunction('queueGroupDismiss', { popup, groupDismissTimer });
  const records = [{ id: 1 }, { id: 2 }];
  queue(records);
  records.unshift({ id: 3 });
  queue([{ id: 4 }]);
  assert.deepEqual(Array.from(popup.groupDismissRecords, record => record.id), [1, 2, 4]);
});

test('offscreen recycling preserves simultaneous card dismissals without reentering layout', () => {
  const pending = new Set();
  const dismissed = [];
  const popup = { service: { dismissRecord(id) { dismissed.push(id); } } };
  const finish = loadFunction('finishCardDismiss', { popup, Qt: { callLater: fn => pending.add(fn) } });
  finish('first');
  finish('second');
  assert.deepEqual(dismissed, []);
  for (const callback of pending) callback();
  assert.deepEqual(dismissed, ['first', 'second']);
});

test('a failed action materializes its group before restoring the card offset', () => {
  const calls = [];
  const historyView = {
    forceLayout() {},
    positionViewAtIndex(index) { calls.push(index); },
  };
  const service = { historyGroups: [{ records: [{ id: 'other' }] }, { records: [{ id: 'target' }] }] };
  const popup = {
    visible: true, restoreAfterOpen: { id: 'target', offset: 18, expandedGroupKey: 'g' },
    restoreReadingPosition() { calls.push(this.readingAnchor.offset); },
  };
  loadFunction('restoreActivationPosition', { popup, service, historyView, ListView: { Beginning: 0 }, anchorRelease: { restart() {} } })();
  assert.deepEqual(calls, [1, 18]);
  assert.equal(popup.expandedGroupKey, 'g');
});

test('hover-close cancellation and open reversal belong to the local notification panel', () => {
  const popup = { visible: true, closing: true, preparing() {}, cancelClose() { closeTimer.stop(); } };
  const content = { animate(open) { assert.equal(popup.closing, false); this.open = open; } };
  const closeTimer = { running: true, stop() { this.running = false; } };
  loadFunction('requestOpen', { popup, content, closeTimer, preview: { visible: true } })();
  assert.equal(closeTimer.running, false);
  assert.equal(content.open, true);
  assert.equal(popup.visible, true);
});

test('notification IPC toggle routes to the focused monitor instead of the last target', () => {
  const bar = fs.readFileSync(path.join(__dirname, '../Bar.qml'), 'utf8');
  let toggled = 0;
  const root = {
    focusedPanel: () => ({ toggleNotifications() { toggled++; } }),
    notificationCenterTarget: { requestOpen() { assert.fail('wrong monitor'); } },
  };
  const match = bar.match(/  function openNotificationCenter\([^]*?\n  \}/);
  vm.runInNewContext(`(${match[0]})`, { root })();
  assert.equal(toggled, 1);
});

test('opening a history card never implicitly dismisses its text', () => {
  const calls = [];
  const card = { record: { id: 1 }, dismissing: false, service: {
    activationPendingId: null,
    markRead: id => calls.push(['read', id]),
    activateRecord: id => { calls.push(id); return false; },
    dismissRecord() { assert.fail('Open must retain history'); },
  } };
  const match = source.match(/    function activate\([^]*?\n    \}/);
  const popup = { activateFromCenter(id) {
    card.record = null;
    card.service.activateRecord(id);
  } };
  vm.runInNewContext(`(${match[0]})`, { card, popup })();
  assert.deepEqual(calls, [['read', 1], 1]);
});
