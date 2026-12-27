const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const geometry = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../MorphGeometry.js'), 'utf8')
  .replace(/^\.pragma library\s*/, ''), geometry);

const body = { x: 0, y: 46, width: 432, height: 447 };
const frame = (trigger, progress, target = body) =>
  geometry.frame(trigger, target, progress, 26, 25, 1);
const near = (a, b) => assert.ok(Math.abs(a - b) < 1e-6, `${a} != ${b}`);

test('X11 blur follows the avatar shoulder across the six rows below the bar', () => {
  const f = frame({ x: 0, y: 3, width: 38, height: 40 }, 1, { ...body, y: 51 });
  const ends = Array.from({ length: 6 }, (_, i) =>
    Math.ceil(geometry.shoulderX(f, f.right, 45.5 + i)));
  for (let i = 1; i < ends.length; i++) assert.ok(ends[i] > ends[i - 1]);
  assert.ok(ends[5] < f.right.join);
  near(geometry.shoulderX(f, f.left, 46), f.left.neck);
});

test('account panel opens at the left inset below the avatar', () => {
  const read = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
  const account = read('Bar.qml').split('id: accountCenter')[1].split('\n      }')[0];
  const binding = account.match(/surface\.bodyLeft: (.*)/)?.[1]
    ?? read('BarMorph.qml').match(/property int bodyLeft: (.*)/)[1];
  const host = { panel: { width: 1920 }, width: 432 };
  const x = vm.runInNewContext(binding, { host, accountCenter: host, Design: { panel: { gap: 12 } } });
  assert.equal(x, 12);
});

test('collapsed outline is exactly the padded trigger and expanded outline preserves the panel', () => {
  const trigger = { x: 392, y: 5, width: 30, height: 30 };
  const closed = frame(trigger, 0);
  near(closed.capTop, 5.5);
  near(closed.bottom, 34.5);
  near(closed.cap, 9.5);
  near(closed.bottomRadius, closed.cap);
  near(closed.left.edge, closed.left.neck);
  near(closed.right.edge, closed.right.neck);
  near(closed.drop + closed.rise, 0);
  const open = frame(trigger, 1);
  near(open.capTop + open.cap, 15);
  near((open.left.neck + open.right.neck) / 2, 407);
  near(open.top - open.rise, 29.86);
  assert.ok(open.top - open.rise < 40);
  near(open.left.edge, 0.5);
  near(open.right.edge, 431.5);
  near(open.top, 46.5);
  near(open.bottom, 492.5);
  near(open.bottomRadius, 25.5);
  near(open.right.join, open.right.turn);
  assert.ok(open.left.join > open.left.turn);
});

test('compact capsule stays centered even when it extends past the right edge', () => {
  const trigger = { x: 410, y: 3, width: 28, height: 28 };
  const compact = { ...body, y: 40 };
  const open = frame(trigger, 1, compact);
  near(open.capTop + open.cap, 13);
  near((open.left.neck + open.right.neck) / 2, 424);
  near(open.right.neck - open.right.edge, 6);
  near(open.top - open.rise, 26.18);
});

test('shoulders remain ordered through fractional, flush and overhanging alignments', () => {
  for (const x of [-6, 0, 0.25, 10, 50.5, 201, 392, 401.75, 402, 408]) {
    const trigger = { x, y: 5, width: 30, height: 30 };
    for (let step = 0; step <= 100; step++) {
      const f = frame(trigger, step / 100);
      near(f.left.neck, x + 0.5);
      near(f.right.neck, x + 29.5);
      assert.ok(f.capTop + f.cap <= f.top - f.rise);
      assert.ok(f.top + f.drop <= f.bottom - f.bottomRadius + 1e-6);
      assert.ok(f.right.edge - f.left.edge >= 2 * f.bottomRadius - 1e-6);
      for (const side of [f.left, f.right]) {
        const points = [side.neck, side.intoJoin, side.join, side.turn, side.outOfTurn, side.edge];
        if (side.neck > side.edge) points.reverse();
        for (let i = 1; i < points.length; i++) assert.ok(points[i] >= points[i - 1] - 1e-6);
        assert.ok(side.aboveJoin >= 0 && side.aboveJoin <= f.rise);
        assert.ok(side.belowTurn >= 0 && side.belowTurn <= f.drop);
      }
    }
  }
});

test('resizing the body leaves the trigger and shoulders in place', () => {
  const trigger = { x: 110, y: 3, width: 212, height: 34 };
  const first = frame(trigger, 1);
  const resized = frame(trigger, 1, { ...body, height: 150 });
  assert.deepEqual(first.left, resized.left);
  assert.deepEqual(first.right, resized.right);
  near(resized.bottom, 195.5);
});
