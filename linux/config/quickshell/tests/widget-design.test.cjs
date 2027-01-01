const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const root = path.resolve(__dirname, '..');
const design = {};
vm.runInNewContext(fs.readFileSync(path.join(root, 'DesignTokens.js'), 'utf8')
  .replace(/^\.pragma library/, ''), design);

test('clock shifts only when necessary and preserves both trigger margins', () => {
  for (const bar of [640, 901, 1920]) {
    for (const time of [54, 86.5]) {
      for (const left of [100, bar / 2 - 20, bar / 2 + 12]) {
        for (const right of [bar / 2 - 10, bar / 2 + 30, bar - 100]) {
          const { x, width } = design.clockBounds(bar, left, right, time)
          const start = Math.ceil(left + 8)
          const end = Math.floor(right - 8)
          assert.equal(width >= time, end - start >= time)
          if (width < time) continue
          assert.ok(x >= start && x + width <= end)
          if (Math.min(bar - 2 * start, 2 * end - bar) >= time)
            assert.equal(x + width / 2, bar / 2)
          else assert.equal(width, Math.ceil(time))
        }
      }
    }
  }
});

test('compact status icons keep adjacent trigger hit areas separate', () => {
  const compact = design.barMetrics(true);
  const comfortable = design.barMetrics(false);
  const trigger = fs.readFileSync(path.join(root, 'PanelTrigger.qml'), 'utf8');
  const outset = Number(trigger.match(/anchors\.margins: -(\d+)/)[1]);
  assert.ok(compact.statusGap >= 2 * outset);
  assert.ok(compact.statusGap < comfortable.statusGap);
});

test('battery notification colors distinguish low readings, charging and critical alerts', () => {
  for (const dark of [true, false]) {
    const theme = design.palette(dark);
    const colors = record => design.notificationColors(theme, record);
    for (const record of [{ tag: 'battery-low' }, { tag: 'battery', value: 19 },
      { appName: 'Bluetooth', summary: 'Bluetooth battery low', urgency: 'critical' }]) {
      assert.equal(colors(record).background, design.warningYellow);
      assert.equal(colors(record).meter, theme.controlWarningText);
      assert.equal(design.criticalNotice(record), false);
    }
    for (const record of [{ tag: 'battery', value: 20 }, { tag: 'battery', value: -1 },
      { tag: 'battery-charging', value: 4 }, { value: 5 }, null]) {
      assert.equal(colors(record).background, theme.controlActive);
      assert.equal(colors(record).meter, theme.controlSliderFill);
    }
    const critical = colors({ tag: 'battery-critical', urgency: 'critical' });
    assert.equal(critical.background, theme.urgent);
    assert.equal(critical.meter, theme.urgent);
  }
});

test('selection and pointer feedback remain independently visible', () => {
  for (const dark of [true, false]) {
    for (const accent of ['', 'ffffff', '000000', 'ff0000', '00ff00', '0000ff', '777777', 'ffcc00']) {
      const theme = design.palette(dark, accent);
      const fills = [];
      for (const selected of [false, true]) {
        const base = selected ? 'controlActive' : 'control';
        for (const [hovered, pressed, state] of [[false, false, ''], [true, false, 'Hover'],
          [true, true, 'Pressed'], [false, true, 'Pressed']]) {
          const fill = design.actionFill(theme, selected, hovered, pressed);
          assert.equal(fill, theme[base + (state || (selected ? '' : 'Surface'))]);
          if (hovered || !pressed) fills.push(fill);
        }
      }
      assert.equal(new Set(fills).size, 6, `dark=${dark}, accent=${accent}`);
      assert.equal(design.actionFill(theme, false, false, false, 'transparent'), 'transparent');
    }
  }
});

// Catch common regressions in QML declarations. Qt lint handles type checking;
// the offscreen tests exercise interaction and geometry.
test('widgets use shared controls, typography and feedback roles', () => {
  const failures = [];
  const files = ['', 'plugins'].flatMap(dir => fs.readdirSync(path.join(root, dir))
    .filter(name => name.endsWith('.qml')).map(name => path.join(dir, name)));
  for (const file of files) {
    const source = fs.readFileSync(path.join(root, file), 'utf8')
      .replace(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, match => match.replace(/[^\n]/g, ' '));
    function check(pattern, message) {
      for (const match of source.matchAll(pattern)) {
        failures.push(`${file}:${source.slice(0, match.index).split('\n').length}: ${message}`);
      }
    }
    if (file !== 'LevelSlider.qml')
      check(/\bSlider\s*\{/g, 'Use LevelSlider for horizontal adjustments.');
    check(/\bfont\.family\s*:\s*["']/g, 'Use controller.fontFamily.');
    check(/\bcontrolActive\s*:\s*[^?\n]+\?\s*[\w.]+\.controlHover\b/g,
      'Selection masks hover; use Design.actionFill.');
    check(/\b(?:pressed|down|hovered|containsMouse)\s*\?\s*[\w.]+\.controlSliderTrack\b/g,
      'Use action feedback colors for pointer states.');
  }
  assert.deepEqual(failures, []);
});
