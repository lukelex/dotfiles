const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { test } = require('node:test');

const helper = path.join(__dirname, '..', 'scripts', 'brightness');

function run(external, args) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'quickshell-brightness-'));
  const scripts = path.join(home, 'dotfiles', 'linux', 'scripts');
  fs.mkdirSync(scripts, { recursive: true });
  fs.copyFileSync(path.resolve(__dirname, '../../../scripts/monitors'), path.join(scripts, 'monitors'));
  fs.writeFileSync(path.join(scripts, '../variables.env'), 'LUCIDE_PATH=/icons\n');
  fs.writeFileSync(path.join(scripts, 'ddcutil'), `#!/usr/bin/bash
echo "$*" >> "$HOME/calls"
case "$1 $2" in
  "detect ") ${external ? "printf 'Display 1\\nI2C bus: /dev/i2c-3\\n'" : ':'} ;;
  *setvcp) [[ $4 == 60 ]] ;;
  *getvcp) echo 'current value = 59' ;;
esac
`, { mode: 0o755 });
  fs.writeFileSync(path.join(scripts, 'notify-send'), '#!/usr/bin/bash\necho notify >> "$HOME/calls"\n', { mode: 0o755 });
  fs.writeFileSync(path.join(scripts, 'backlight'), '#!/usr/bin/bash\necho "backlight:$*" >> "$HOME/calls"\necho 42\n');
  fs.chmodSync(path.join(scripts, 'backlight'), 0o755);
  const binary = process.env.QS_TEST_RUST_BACKEND;
  fs.writeFileSync(path.join(scripts, 'light'), `#!/bin/sh
case "$1" in
  -G) echo backlight:get >> "$HOME/calls"; echo 42.6 ;;
  -S) echo "backlight:set $2" >> "$HOME/calls" ;;
esac
`, { mode: 0o755 });
  fs.writeFileSync(path.join(scripts, 'u_keeb-backlight'), '#!/bin/sh\necho "keyboard:$*" >> "$HOME/calls"\n', { mode: 0o755 });
  const data = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../system-settings/preferences.json')));
  data.display.linkBrightness = true;
  fs.writeFileSync(path.join(home, 'preferences.json'), JSON.stringify(data));
  try {
    const value = execFileSync(binary || helper, binary ? ['brightness', ...args] : args, { encoding: 'utf8', env: {
      DOTFILES_PREFERENCES: path.join(home, 'preferences.json'),
      HOME: home, XDG_RUNTIME_DIR: home, PATH: `${scripts}:/usr/bin`,
    } }).trim();
    return [value, ...fs.readFileSync(path.join(home, 'calls'), 'utf8').trim().split('\n')];
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
}

test('brightness helper uses DDC controls when an external display is available', () => {
  assert.deepEqual(run(true, ['set', '60']), ['59', 'detect', '--bus=3 setvcp 10 60', '--bus=3 getvcp 10']);
  assert.throws(() => run(true, ['set', '61']));
});

test('brightness helper falls back to the internal backlight without an external display', () => {
  assert.deepEqual(run(false, ['get']), ['42', 'detect', 'backlight:get']);
  if (process.env.QS_TEST_RUST_BACKEND)
    assert.deepEqual(run(false, ['set','37']), ['42','detect','backlight:set 37','keyboard:set 37 quiet','backlight:get']);
});
