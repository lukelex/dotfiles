const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { test } = require('node:test');

const source = fs.readFileSync(require.resolve('../DesignTokens.js'), 'utf8');
const palette = vm.runInNewContext(source.replace(/^\.pragma library/, '') + '\npalette');

function luminance(hex) {
  const channels = hex.slice(1).match(/../g).map(value => parseInt(value, 16) / 255);
  return channels.reduce((sum, channel, i) => sum + [0.2126, 0.7152, 0.0722][i]
    * (channel <= 0.04045 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4)), 0);
}

for (const dark of [true, false]) {
  test(`${dark ? 'dark' : 'light'} controls preserve text and icon contrast with custom accents`, () => {
    for (const accent of ['', 'ffffff', '000000', 'ff0000', '00ff00', '0000ff', '777777', 'ffcc00']) {
      const colors = palette(dark, accent);
      for (const background of ['Surface', 'Hover', 'Pressed', 'Active', 'ActiveHover', 'ActivePressed', 'SliderTrack']) {
        for (const foreground of ['PrimaryText', 'SecondaryText', 'WarningText', 'ActiveIcon']) {
          const a = luminance(colors['control' + background]);
          const b = luminance(colors['control' + foreground]);
          const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
          assert.ok(ratio >= (foreground === 'ActiveIcon' ? 3 : 4.5),
            `${foreground} on ${background} with ${accent || 'default'} accent: ${ratio}`);
        }
      }
    }
  });
}
