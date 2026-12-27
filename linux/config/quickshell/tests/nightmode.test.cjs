const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

const config = path.resolve(__dirname, '../../gammastep');

for (const name of ['night-mode-sunset', 'gammastep']) {
  test(`${name} does not parse shell variables as a systemd EnvironmentFile`, () => {
    const unit = fs.readFileSync(path.join(config, `${name}.service`), 'utf8');
    assert.doesNotMatch(unit, /^EnvironmentFile=.*variables\.env/m);
    assert.doesNotMatch(unit, /^After=.*\bgraphical\.target\b/m);
  });
}

for (const state of ['true', 'false', 'error']) {
  test(`sunset offer with helper state ${state}`, t => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'nightmode-test-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const dotfiles = path.join(home, 'dotfiles');
    const bin = path.join(home, 'bin');
    const cache = path.join(home, 'cache');
    const runtime = path.join(home, 'run');
    const sent = path.join(home, 'sent');
    const helper = path.join(dotfiles, 'linux/config/quickshell/scripts/nightmode');
    fs.mkdirSync(path.dirname(helper), { recursive: true });
    for (const dir of [bin, runtime, path.join(cache, 'weather')])
      fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dotfiles, 'linux/variables.env'), 'DOTFILES="${DOTFILES:-$HOME/dotfiles}"\nLUCIDE_PATH="$DOTFILES/linux/config/lucide/svg"\n');
    fs.writeFileSync(helper, `#!/bin/bash\n${state === 'error' ? 'exit 1' : `echo ${state}`}\n`, { mode: 0o755 });
    fs.writeFileSync(path.join(bin, 'loginctl'), '#!/bin/bash\nexit 0\n', { mode: 0o755 });
    fs.writeFileSync(path.join(bin, 'pidof'), '#!/bin/bash\nexit 1\n', { mode: 0o755 });
    fs.writeFileSync(path.join(bin, 'notify-send'), '#!/bin/bash\necho sent > "$SENT"\necho 42 >&3\n', { mode: 0o755 });
    const now = Math.floor(Date.now() / 1000);
    fs.writeFileSync(path.join(cache, 'weather/current.json'), JSON.stringify({ sys: { sunrise: now - 3600, sunset: now - 60 } }));
    const env = { ...process.env, HOME: home, PATH: `${bin}:${process.env.PATH}`, XDG_CACHE_HOME: cache, XDG_STATE_HOME: path.join(home, 'state'), XDG_RUNTIME_DIR: runtime, SENT: sent };
    delete env.DOTFILES;
    const result = spawnSync('bash', [path.join(config, 'night-mode-sunset')], { env, encoding: 'utf8', timeout: 5000 });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.existsSync(sent), state === 'false');
    assert.equal(fs.existsSync(path.join(runtime, 'night-mode-sunset-notification-id')), false);
  });
}

test('turning night mode off suppresses offers until the next night', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'nightmode-test-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const dotfiles = path.join(home, 'dotfiles');
  const bin = path.join(home, 'bin');
  const cache = path.join(home, 'cache/weather');
  const runtime = path.join(home, 'run');
  const state = path.join(home, 'state/dotfiles');
  const helper = path.join(dotfiles, 'linux/config/quickshell/scripts/nightmode');
  const sent = path.join(home, 'sent');
  const closed = path.join(home, 'closed');
  for (const dir of [path.dirname(helper), bin, cache, runtime, state])
    fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dotfiles, 'linux/variables.env'), 'DOTFILES="${DOTFILES:-$HOME/dotfiles}"\nLUCIDE_PATH="$DOTFILES/linux/config/lucide/svg"\n');
  fs.copyFileSync(path.resolve(__dirname, '../scripts/nightmode'), helper);
  for (const [name, body] of Object.entries({
    date: 'if [[ $# == 1 && $1 == +%s ]]; then echo "$NOW"; else /usr/bin/date "$@"; fi',
    systemctl: 'if [[ $3 == show ]]; then echo inactive; fi',
    gammastep: 'exit 0',
    loginctl: 'exit 0',
    pidof: 'exit 1',
    'notify-send': 'echo sent >> "$SENT"; echo 42 >&3',
    gdbus: 'echo closed >> "$CLOSED"',
  }))
    fs.writeFileSync(path.join(bin, name), `#!/bin/bash\n${body}\n`, { mode: 0o755 });

  const at = (day, hour) => Math.floor(Date.UTC(2026, 11, day, hour) / 1000);
  const env = { ...process.env, HOME: home, DOTFILES: dotfiles, PATH: `${bin}:${process.env.PATH}`,
    DBUS_SESSION_BUS_ADDRESS: `unix:path=${runtime}/absent`,
    XDG_CACHE_HOME: path.join(home, 'cache'), XDG_STATE_HOME: path.join(home, 'state'),
    XDG_RUNTIME_DIR: runtime, TZ: 'UTC', SENT: sent, CLOSED: closed };
  const run = (script, action) => {
    const result = spawnSync('bash', action ? [script, action] : [script], { env, encoding: 'utf8', timeout: 5000 });
    assert.equal(result.status, 0, result.stderr);
  };
  const weather = (day) => fs.writeFileSync(path.join(cache, 'current.json'),
    JSON.stringify({ sys: { sunrise: at(day, 7), sunset: at(day, 17) } }));
  const offer = () => run(path.join(config, 'night-mode-sunset'));

  weather(11);
  env.NOW = String(at(11, 16));
  run(helper, 'off');
  assert.equal(fs.readFileSync(path.join(state, 'night-mode-last-off'), 'utf8').trim(), env.NOW);
  env.NOW = String(at(11, 18));
  offer();
  assert.equal(fs.existsSync(sent), true, 'an off before sunset should not suppress the new night');

  fs.rmSync(sent);
  fs.writeFileSync(path.join(runtime, 'night-mode-sunset-notification-id'), '42\n');
  env.NOW = String(at(11, 22));
  run(helper, 'off');
  assert.equal(fs.existsSync(path.join(runtime, 'night-mode-sunset-notification-id')), false);
  assert.equal(fs.existsSync(closed), true, 'an existing offer should be closed');
  offer();
  assert.equal(fs.existsSync(sent), false);

  weather(12);
  env.NOW = String(at(12, 3));
  offer();
  assert.equal(fs.existsSync(sent), false, 'the decision should persist past midnight');

  env.NOW = String(at(12, 18));
  offer();
  assert.equal(fs.existsSync(sent), true, 'the next night should offer night mode again');
});
