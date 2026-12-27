const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const root = path.resolve(__dirname, '..');
const design = {};
vm.runInNewContext(fs.readFileSync(path.join(root, 'DesignTokens.js'), 'utf8')
  .replace(/^\.pragma library/, ''), design);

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
