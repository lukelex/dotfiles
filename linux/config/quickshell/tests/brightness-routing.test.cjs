const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawn } = require('node:child_process');
const { test } = require('node:test');

const helper = path.join(__dirname, '..', 'scripts', 'brightness');

test('slider sends one resident write, confirms actual levels and retains script fallback', () => {
  const source = fs.readFileSync(path.join(__dirname, '..', 'Bar.qml'), 'utf8');
  const osd = [];
  const requests = [];
  const brightnessChannel = {
    enabled: true, generation: 1, wanted: true, sequence: 0,
    request(data) { requests.push({ ...data }); return true; },
  };
  const brightnessSet = { running: false };
  const root = {
    brightness: 35,
    get brightnessBusy() { return brightnessChannel.applying || brightnessSet.running; },
    notificationService: { showOsd(...args) { osd.push(args); } },
  };
  for (const name of ['setBrightness', 'finishBrightness', 'readPercentage']) {
    const body = source.match(new RegExp(`  function ${name}\\([^]*?\\n  \\}`))[0];
    root[name] = require('node:vm').runInNewContext(`(${body})`, {
      root, brightnessChannel, brightnessSet, brightnessStatus: {},
    });
  }
  root.setBrightness(59.8);
  root.setBrightness(72);
  assert.deepEqual(requests, [{ id: 1, op: 'set', value: 60 }]);
  assert.equal(brightnessSet.running, false);
  assert.deepEqual(osd, []);
  root.finishBrightness('59');
  assert.equal(root.brightness, 59);
  brightnessChannel.request = () => false;
  root.setBrightness(70);
  assert.equal(root.brightnessBusy, false);
  assert.ok(Number.isNaN(root.brightness));
  assert.deepEqual(osd, [['Brightness', 59, 'sun']]);
  brightnessChannel.enabled = false;
  root.brightness = 59;
  root.setBrightness(70);
  assert.deepEqual(brightnessSet, { running: true, value: 70 });
});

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
  const rounded = process.env.QS_TEST_RUST_BACKEND ? '43' : '42';
  assert.deepEqual(run(false, ['get']), [rounded, 'detect', 'backlight:get']);
  if (process.env.QS_TEST_RUST_BACKEND)
    assert.deepEqual(run(false, ['set','37']), [rounded,'detect','backlight:set 37','keyboard:set 37 quiet','backlight:get']);
});

test('resident brightness binds writes to the observed display and returns readback', {
  skip: !process.env.QS_TEST_RUST_BACKEND, timeout: 10000,
}, async t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'brightness-worker-'));
  const display = serial => fs.writeFileSync(path.join(home, 'display'),
    `Display 1\nI2C bus: /dev/i2c-3\nSerial number: ${serial}\n`);
  display('A');
  fs.writeFileSync(path.join(home, 'ddcutil'), `#!/bin/sh
case "$1 $2" in
  "detect ") /usr/bin/cat "$HOME/display" ;;
  *setvcp) echo "$*" >> "$HOME/writes"; [ "$4" = 60 ] ;;
  *getvcp) echo 'current value = 59' ;;
esac
`, { mode: 0o755 });
  const child = spawn(process.env.QS_TEST_RUST_BACKEND, ['serve'], {
    env: { HOME: home, XDG_RUNTIME_DIR: home, PATH: home },
  });
  t.after(() => {
    child.kill();
    fs.rmSync(home, { recursive: true, force: true });
  });
  const lines = require('node:readline').createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  const receive = async () => JSON.parse((await lines.next()).value);
  const send = (op, data) => child.stdin.write(JSON.stringify({
    module: 'brightness-set', generation: 1, op, data,
  }) + '\n');
  let id = 0;
  async function request(value) {
    send('request', { id: ++id, op: value === undefined ? 'get' : 'set', value });
    const reply = await receive();
    assert.equal(reply.event, 'data');
    assert.equal(reply.data.id, id);
    return reply.data;
  }
  assert.equal((await receive()).event, 'ready');
  send('start');
  assert.ok((await request(60)).error);
  assert.equal((await request()).text, '59');
  assert.equal((await request(60)).text, '59');
  display('B');
  assert.match((await request(60)).error, /changed/);
  assert.equal((await request()).text, '59');
  display('C');
  assert.match((await request()).error, /changed/);
  assert.ok((await request(60)).error, 'a queued write cannot move to the new display');
  assert.equal((await request()).text, '59');
  assert.ok((await request(61)).error);
  assert.equal(fs.readFileSync(path.join(home, 'writes'), 'utf8'),
    '--bus=3 setvcp 10 60\n--bus=3 setvcp 10 61\n');
  send('stop');
  assert.equal((await receive()).event, 'stopped');
});
