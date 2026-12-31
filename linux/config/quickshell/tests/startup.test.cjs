const assert = require('node:assert/strict');
const fs = require('node:fs');
const net = require('node:net');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

const launcher = path.resolve(__dirname, '../scripts/quickshell');

test('Both sessions require Rust even with a stale Python override', async t => {
  const { run, home, hyprland } = await fixture(t, false);
  const absent = run();
  assert.equal(absent.status, 1);
  assert.match(absent.stderr, /Rust backend missing/);
  const binary = path.join(home, 'dotfiles/linux/config/quickshell/backend/target/release/qs-backend');
  fs.mkdirSync(path.dirname(binary), { recursive: true });
  fs.writeFileSync(binary, '', { mode: 0o755 });
  assert.equal(run([], { QS_BACKEND: 'rust' }).status, 1);
  fs.writeFileSync(path.join(path.dirname(binary), 'qs-audio'), '', { mode: 0o755 });
  assert.equal(run([], { QS_BACKEND: 'rust' }).status, 1);
  fs.writeFileSync(path.join(path.dirname(binary), 'qs-desktop'), '', { mode: 0o755 });
  assert.equal(run().calls.at(-1).env.QS_BACKEND, 'rust');
  const wayland = run([], { XDG_RUNTIME_DIR: hyprland.runtime, HYPRLAND_INSTANCE_SIGNATURE: hyprland.signature,
    WAYLAND_DISPLAY: 'wayland-1', XDG_SESSION_TYPE: 'wayland', DISPLAY: undefined, I3SOCK: undefined });
  assert.equal(wayland.calls.at(-1).env.QS_BACKEND, 'rust');
  assert.equal(run([], { QS_BACKEND: 'python' }).calls.at(-1).env.QS_BACKEND, 'rust');
  assert.equal(run([], { QS_BACKEND: 'rust' }).calls.at(-1).env.QS_BACKEND, 'rust');
});

test('build before activation and never switch services to Python', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'qs-backend-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const scripts = path.join(root, 'quickshell', 'scripts');
  fs.mkdirSync(scripts, { recursive: true });
  const helper = path.join(scripts, 'backend');
  fs.copyFileSync(path.join(path.dirname(launcher), 'backend'), helper);
  const lock = path.join(root, 'quickshell', 'lock', 'x11');
  fs.mkdirSync(lock, { recursive: true });
  for (const file of ['wayland-lock.qml', 'lock/LockScreen.qml', 'lock/LockBackdrop.qml'])
    fs.writeFileSync(path.join(root, 'quickshell', file), 'fixture');
  fs.writeFileSync(path.join(lock, 'build'), `#!/bin/sh
set -eu
cd "$HOME/quickshell/backend/target/release"
mkdir -p lock-pam
for service in qs-fingerprint system-local-login system-login system-auth; do
  echo fixture > "lock-pam/$service"
done
if [ "$FAIL" != pam ]; then cp auth_qs qs-lock-pam; fi
`, { mode: 0o755 });
  fs.writeFileSync(path.join(root, 'systemctl'), '#!/bin/sh\necho "$*" >> "$HOME/calls"\n', { mode: 0o755 });
  fs.writeFileSync(path.join(root, 'cargo'), `#!/bin/sh
set -eu
[ "$1 $2 $3" = 'build --locked --release' ]
[ "$FAIL" != yes ] || exit 1
mkdir -p "$HOME/quickshell/backend/target/release"
for binary in qs-backend qs-audio qs-desktop qs-picker qs-lookup qs-share qs-opencode qs-clipboard qs-wallpaper network-monitor auth_qs; do
  printf '%s\\n' '#!/bin/sh' 'echo "$(basename "$0") $*"' > "$HOME/quickshell/backend/target/release/$binary"
  chmod +x "$HOME/quickshell/backend/target/release/$binary"
done
`, { mode: 0o755 });
  const run = (action, fail = '') => spawnSync('/usr/bin/bash', [helper, action], {
    env: { HOME: root, PATH: `${root}:/usr/bin:/bin`, FAIL: fail }, encoding: 'utf8',
  });
  assert.equal(run('rust', 'yes').status, 1);
  const incomplete = run('build', 'pam');
  assert.equal(incomplete.status, 1);
  assert.match(incomplete.stderr, /Missing Wayland authentication helper/);
  assert.equal(run('status').stdout.trim(), 'rust');
  assert.equal(fs.existsSync(path.join(root, 'calls')), false);
  const owner = (...args) => spawnSync('/usr/bin/bash', [helper, 'run', ...args], {
    env: { HOME: root, PATH: `${root}:/usr/bin:/bin` }, encoding: 'utf8',
  }).stdout.trim();
  assert.equal(run('build').status, 0);
  assert.equal(owner('clipboard', 'fallback'), 'qs-clipboard fallback');
  assert.equal(owner('session-lock', 'serve'), 'qs-backend session-lock serve');
  assert.equal(owner('session-idle'), 'qs-backend session-idle');
  assert.equal(owner('displays'), 'qs-backend displays');
  assert.equal(owner('keyboard-repeat'), 'qs-backend keyboard-repeat');
  assert.equal(owner('network-monitor', '--once'), 'network-monitor --once');
  assert.equal(owner('updates', 'scheduled'), 'qs-desktop updates scheduled');
  assert.equal(fs.existsSync(path.join(root, 'calls')), false);
  const activation = run('rust');
  assert.equal(activation.status, 0);
  assert.equal(activation.stdout.trim(), 'qs-backend shell-unit rust');
  assert.equal(run('rebuild').stdout.trim(), 'qs-backend shell-unit rebuild');
  assert.equal(run('status').stdout.trim(), 'rust');
  assert.equal(owner('network-monitor', '--once'), 'network-monitor --once');
  assert.equal(owner('session-idle'), 'qs-backend session-idle');
  assert.equal(owner('session-idle', 'start'), 'qs-backend session-idle start');
  assert.equal(owner('session-idle', 'check'), 'qs-backend session-idle check');
  assert.equal(owner('keyboard-repeat'), 'qs-backend keyboard-repeat');
  assert.equal(owner('autolocking', 'warn', '10'), 'qs-backend autolocking warn 10');
  assert.equal(owner('usb-storage', 'startup'), 'qs-backend usb-storage startup');
  assert.equal(owner('settings', 'get', 'audio'), 'qs-backend settings get audio');
  assert.equal(owner('session-lock', 'ready'), 'qs-backend session-lock ready');
  assert.equal(owner('night-light'), 'qs-backend settings run-night-light');
  assert.equal(owner('updates', 'scheduled'), 'qs-desktop updates scheduled');
  assert.equal(owner('appearance', 'restore', 'dark'), 'qs-desktop appearance restore dark');
  assert.equal(owner('wallpaper', 'startup'), 'qs-wallpaper startup');
  assert.equal(owner('displays', 'defer'), 'qs-backend displays defer');
  for (const file of ['network-monitor/monitor.py', ...['monitors', 'session-idle', 'session-lock',
    'settings', 'appearance', 'updates', 'usb-storage'].map(name => `system-settings/${name}.py`)]) {
    fs.mkdirSync(path.join(root, path.dirname(file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), 'import sys\nprint(sys.argv[0].split("/")[-1], *sys.argv[1:])\n');
  }
  fs.unlinkSync(path.join(root, 'quickshell/backend/target/release/network-monitor'));
  assert.equal(owner('network-monitor', '--once'), '');
  assert.equal(owner('session-idle'), 'qs-backend session-idle');
  assert.equal(run('rebuild', 'yes').status, 1);
  assert.equal(run('status').stdout.trim(), 'rust');
  assert.equal(run('python').status, 2);
  assert.equal(owner('session-lock', 'serve'), 'qs-backend session-lock serve');
  assert.equal(fs.existsSync(path.join(root, 'calls')), false);
});

test('session startup only falls back before unit dispatch', async t => {
  const { run, home } = await fixture(t);
  const binary = path.join(home, 'dotfiles/linux/config/quickshell/backend/target/release/qs-backend');
  fs.mkdirSync(path.dirname(binary), { recursive: true });
  fs.writeFileSync(binary, `#!/bin/sh
[ "$1" = shell-unit ] || exit 2
[ "$2" = probe ] && exit 0
[ "$2" = i3 ] || exit 3
exit "$RESULT"
`, { mode: 0o755 });
  for (const status of [0, 1, 77]) {
    const result = run(['--session-start'], { RESULT: String(status) });
    assert.equal(result.status, status === 77 ? 0 : status);
    assert.equal(result.calls.length, status === 77 ? 4 : 0);
  }
});

test('desktop shortcuts select Rust once, preserve arguments and fall back before execution', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'qs-shortcuts-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const qs = path.join(home, 'dotfiles/linux/config/quickshell');
  const dropin = path.join(home, '.config/systemd/user/quickshell.service.d');
  const release = path.join(qs, 'backend/target/release');
  for (const dir of [path.join(qs, 'scripts'), dropin, release]) fs.mkdirSync(dir, { recursive: true });
  fs.copyFileSync(path.join(__dirname, '../scripts/native'), path.join(qs, 'scripts/native'));
  for (const name of ['qs-backend', 'qs-desktop'])
    fs.writeFileSync(path.join(release, name), '#!/bin/sh\nprintf "%s\\n" "${0##*/}" "$@"\nexit 7\n', { mode: 0o755 });
  fs.writeFileSync(path.join(home, 'playerctl'), '#!/bin/sh\necho legacy\n', { mode: 0o755 });
  const run = name => spawnSync('bash', [path.join(__dirname, '../../../scripts', name), 'toggle'], {
    env: { HOME: home, PATH: `${home}:/usr/bin:/bin` }, encoding: 'utf8',
  });
  assert.equal(run('music').status, 7);
  assert.equal(run('music').stdout, 'qs-backend\nhelper\nmusic\ntoggle\n');
  assert.equal(run('theme').stdout, 'qs-desktop\ntheme\ntoggle\n');
  const choice = path.join(dropin, '60-dotfiles-backend.conf');
  fs.writeFileSync(choice, '[Service]\nEnvironment=QS_BACKEND=python\n');
  assert.equal(run('music').status, 7);
  fs.writeFileSync(choice, '[Service]\nEnvironment=QS_BACKEND=rust\n');
  assert.equal(run('music').status, 7);
  fs.unlinkSync(path.join(release, 'qs-backend'));
  assert.equal(run('music').stdout, 'legacy\n');
});

async function fixture(t, installed = true) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'qs-startup-'));
  const socket = path.join(directory, 'i3.sock');
  const hyprland = {
    runtime: path.join(directory, 'runtime'),
    signature: 'hypr-test',
  };
  const hyprlandDirectory = path.join(hyprland.runtime, 'hypr', hyprland.signature);
  const servers = [net.createServer(), net.createServer(), net.createServer()];
  t.after(async () => {
    await Promise.all(servers.filter(server => server.listening)
      .map(server => new Promise(resolve => server.close(resolve))));
    fs.rmSync(directory, { recursive: true, force: true });
  });
  fs.mkdirSync(hyprlandDirectory, { recursive: true });
  await Promise.all([
    [servers[0], socket],
    [servers[1], path.join(hyprlandDirectory, '.socket.sock')],
    [servers[2], path.join(hyprlandDirectory, '.socket2.sock')],
  ].map(([server, path]) => new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(path, resolve);
  })));
  assert.ok(fs.statSync(socket).isSocket());

  const bin = path.join(directory, 'bin');
  const home = path.join(directory, 'fake home');
  const log = path.join(directory, 'calls.jsonl');
  fs.mkdirSync(bin);
  fs.mkdirSync(home);
  if (installed) {
    const release = path.join(home, 'dotfiles/linux/config/quickshell/backend/target/release');
    fs.mkdirSync(release, { recursive: true });
    for (const name of ['qs-backend', 'qs-audio', 'qs-desktop'])
      fs.writeFileSync(path.join(release, name), '#!/bin/sh\nexit 77\n', { mode: 0o755 });
  }
  fs.writeFileSync(log, '');
  const mock = `#!${process.execPath}
const fs = require('node:fs');
const path = require('node:path');
const command = path.basename(process.argv[1]);
const args = process.argv.slice(2);
fs.appendFileSync(process.env.CALL_LOG, JSON.stringify({
  command, args, env: process.env, pid: process.pid,
}) + '\\n');
if (command === 'i3') {
  process.stdout.write(process.env.DISCOVER_SOCKET || '');
  process.exit(Number(process.env.DISCOVER_STATUS || 0));
}
if (command === 'systemctl' && args[1] === 'import-environment') {
  process.exit(Number(process.env.IMPORT_STATUS || 0));
}
if (command === 'quickshell') process.exit(Number(process.env.LAUNCH_STATUS || 0));
if (command === 'sleep') process.exit(99);
`;
  for (const command of ['i3', 'systemctl', 'quickshell', 'sleep']) {
    fs.writeFileSync(path.join(bin, command), mock, { mode: 0o755 });
  }

  return {
    socket,
    hyprland,
    home,
    directory,
    run(args = [], overrides = {}) {
      // Do not inherit login credentials, BASH_ENV, or the real command search path.
      const env = {
        PATH: bin,
        HOME: home,
        DISPLAY: ':987',
        I3SOCK: socket,
        XDG_SESSION_TYPE: 'x11',
        CALL_LOG: log,
        DISCOVER_SOCKET: socket,
        ...overrides,
      };
      for (const name of Object.keys(env)) {
        if (env[name] === undefined) delete env[name];
      }
      fs.writeFileSync(log, '');
      const result = spawnSync('/usr/bin/bash', ['--noprofile', '--norc', launcher, ...args], {
        cwd: directory,
        env,
        encoding: 'utf8',
        timeout: 2000,
        killSignal: 'SIGKILL',
      });
      assert.ifError(result.error);
      assert.equal(result.signal, null, result.stderr);
      const calls = fs.readFileSync(log, 'utf8').trim().split('\n').filter(Boolean).map(JSON.parse);
      return { ...result, calls };
    },
  };
}

function commands(result) {
  return result.calls.map(({ command, args }) => [command, ...args]);
}

test('session checks validate i3 and Hyprland without starting another shell', async t => {
  const f = await fixture(t);
  for (const env of [{}, {
    HYPRLAND_INSTANCE_SIGNATURE: f.hyprland.signature,
    WAYLAND_DISPLAY: 'wayland-test',
    XDG_RUNTIME_DIR: f.hyprland.runtime,
  }]) {
    const result = f.run(['--session-check'], env);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(result.calls, []);
  }
});

for (const args of [[], ['--session-start'], ['--session-check']]) {
  test(`missing DISPLAY fails before discovery, retries, or launch (${args[0] || 'default'})`, async t => {
    const f = await fixture(t);
    for (const DISPLAY of [undefined, '']) {
      const result = f.run(args, { DISPLAY, I3SOCK: undefined });
      assert.equal(result.status, 1);
      assert.match(result.stderr, /active i3 or Hyprland session/);
      assert.deepEqual(result.calls, []);
    }
  });
}

test('valid socket execs the default shell with the HOME config and verbatim arguments', async t => {
  const f = await fixture(t);
  const forwarded = ['--verbose', 'argument with spaces', '', 'literal;$HOME'];
  const result = f.run(forwarded, { LAUNCH_STATUS: '23' });
  assert.equal(result.status, 23);
  assert.deepEqual(commands(result), [
    ['quickshell', '--path', path.join(f.home, 'dotfiles/linux/config/quickshell/shell.qml'), ...forwarded],
  ]);
  assert.equal(result.calls[0].pid, result.pid, 'quickshell must replace Bash via exec');
  assert.equal(result.calls[0].env.DISPLAY, ':987');
  assert.equal(result.calls[0].env.I3SOCK, f.socket);
  assert.equal(result.calls[0].env.HOME, f.home);
});

for (const state of ['missing', 'stale', 'regular file']) {
  test(`${state} I3SOCK is discovered exactly once and exported`, async t => {
    const f = await fixture(t);
    const invalid = path.join(f.directory, 'not-a-socket');
    if (state === 'regular file') fs.writeFileSync(invalid, 'not a socket');
    const result = f.run([], { I3SOCK: state === 'missing' ? undefined : invalid });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(commands(result), [
      ['i3', '--get-socketpath'],
      ['quickshell', '--path', path.join(f.home, 'dotfiles/linux/config/quickshell/shell.qml')],
    ]);
    assert.equal(result.calls[1].env.I3SOCK, f.socket);
  });
}

for (const failure of ['nonzero', 'empty', 'stale', 'regular file']) {
  test(`discovery ${failure} exits within two seconds without retries or startup`, async t => {
    const f = await fixture(t);
    const invalid = path.join(f.directory, 'invalid-discovered-socket');
    if (failure === 'regular file') fs.writeFileSync(invalid, 'not a socket');
    for (const args of [[], ['--session-start']]) {
      const result = f.run(args, {
        I3SOCK: undefined,
        DISCOVER_STATUS: failure === 'nonzero' ? '1' : '0',
        DISCOVER_SOCKET: failure === 'nonzero' ? f.socket : failure === 'empty' ? '' : invalid,
      });
      assert.equal(result.status, 1);
      assert.match(result.stderr, /no ready i3 IPC socket/);
      assert.deepEqual(commands(result), [['i3', '--get-socketpath']]);
    }
  });
}

test('session startup imports only session environment before replacing a lingering shell', async t => {
  const f = await fixture(t);
  const XAUTHORITY = path.join(f.home, 'fake Xauthority');
  for (let attempt = 0; attempt < 2; attempt++) {
    const result = f.run(['--session-start'], {
      XAUTHORITY,
      OPEN_WEATHER_API_KEY: 'synthetic-weather-value',
      AWS_SECRET_ACCESS_KEY: 'synthetic-aws-value',
      GITHUB_TOKEN: 'synthetic-github-value',
    });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(commands(result), [
      ['systemctl', '--user', 'unset-environment', 'HYPRLAND_INSTANCE_SIGNATURE', 'WAYLAND_DISPLAY'],
      ['systemctl', '--user', 'import-environment', 'DISPLAY', 'I3SOCK', 'XDG_SESSION_TYPE', 'XAUTHORITY'],
      ['systemctl', '--user', 'restart', 'quickshell.service'],
    ]);
    for (const call of result.calls) {
      assert.equal(call.env.DISPLAY, ':987');
      assert.equal(call.env.I3SOCK, f.socket);
      assert.equal(call.env.XDG_SESSION_TYPE, 'x11');
      assert.equal(call.env.XAUTHORITY, XAUTHORITY);
    }
    assert.equal(result.calls[2].pid, result.pid, 'systemctl restart must replace Bash');
  }
});

test('unset or empty XAUTHORITY clears the manager value before importing the discovered session', async t => {
  const f = await fixture(t);
  for (const XAUTHORITY of [undefined, '']) {
    const result = f.run(['--session-start'], { I3SOCK: undefined, XAUTHORITY });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(commands(result), [
      ['i3', '--get-socketpath'],
      ['systemctl', '--user', 'unset-environment', 'HYPRLAND_INSTANCE_SIGNATURE', 'WAYLAND_DISPLAY'],
      ['systemctl', '--user', 'unset-environment', 'XAUTHORITY'],
      ['systemctl', '--user', 'import-environment', 'DISPLAY', 'I3SOCK', 'XDG_SESSION_TYPE'],
      ['systemctl', '--user', 'restart', 'quickshell.service'],
    ]);
    assert.equal(result.calls[2].env.I3SOCK, f.socket);
    assert.equal(result.calls[2].env.XAUTHORITY, XAUTHORITY);
  }
});

test('failed environment import blocks service startup', async t => {
  const f = await fixture(t);
  for (const XAUTHORITY of [undefined, path.join(f.home, 'fake Xauthority')]) {
    const result = f.run(['--session-start'], { XAUTHORITY, IMPORT_STATUS: '42' });
    assert.equal(result.status, 42);
    assert.deepEqual(commands(result), [
      ['systemctl', '--user', 'unset-environment', 'HYPRLAND_INSTANCE_SIGNATURE', 'WAYLAND_DISPLAY'],
      ...(XAUTHORITY ? [] : [['systemctl', '--user', 'unset-environment', 'XAUTHORITY']]),
      ['systemctl', '--user', 'import-environment', 'DISPLAY', 'I3SOCK', 'XDG_SESSION_TYPE', ...(XAUTHORITY ? ['XAUTHORITY'] : [])],
    ]);
  }
});

test('unit is not pulled in by default.target or ordered after graphical.target', () => {
  const unit = fs.readFileSync(path.join(__dirname, '../quickshell.service'), 'utf8');
  const directives = unit.replace(/\\\r?\n/g, ' ').split(/\r?\n/)
    .map(line => line.trim()).filter(line => line && !/^[#;]/.test(line));
  for (const line of directives) {
    const match = line.match(/^(WantedBy|After)\s*=\s*(.*)$/);
    if (!match) continue;
    const forbidden = match[1] === 'WantedBy' ? 'default.target' : 'graphical.target';
    assert.ok(!match[2].split(/\s+/).includes(forbidden), `Forbidden startup dependency: ${line}`);
  }
});

test('unit launches the shell without requiring a NordVPN group', () => {
  const unit = fs.readFileSync(path.join(__dirname, '../quickshell.service'), 'utf8');
  assert.match(unit, /^ExecStart=%h\/dotfiles\/linux\/config\/quickshell\/scripts\/quickshell$/m);
  assert.doesNotMatch(unit, /newgrp/);
});

test('Hyprland launches the default shell with its Wayland environment', async t => {
  const f = await fixture(t);
  const result = f.run([], {
    DISPLAY: undefined,
    I3SOCK: undefined,
    HYPRLAND_INSTANCE_SIGNATURE: f.hyprland.signature,
    WAYLAND_DISPLAY: 'wayland-test',
    XDG_RUNTIME_DIR: f.hyprland.runtime,
    XDG_SESSION_TYPE: 'wayland',
    LAUNCH_STATUS: '23',
  });
  assert.equal(result.status, 23);
  assert.deepEqual(commands(result), [
    ['quickshell', '--path', path.join(f.home, 'dotfiles/linux/config/quickshell/shell.qml')],
  ]);
  assert.equal(result.calls[0].env.HYPRLAND_INSTANCE_SIGNATURE, f.hyprland.signature);
  assert.equal(result.calls[0].env.WAYLAND_DISPLAY, 'wayland-test');
});

test('Hyprland startup clears i3 variables before importing Wayland plumbing', async t => {
  const f = await fixture(t);
  const result = f.run(['--session-start'], {
    HYPRLAND_INSTANCE_SIGNATURE: f.hyprland.signature,
    WAYLAND_DISPLAY: 'wayland-test',
    XDG_RUNTIME_DIR: f.hyprland.runtime,
    XDG_SESSION_TYPE: 'wayland',
  });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(commands(result), [
    ['systemctl', '--user', 'unset-environment', 'DISPLAY', 'I3SOCK', 'XAUTHORITY'],
    ['systemctl', '--user', 'import-environment', 'HYPRLAND_INSTANCE_SIGNATURE', 'WAYLAND_DISPLAY', 'XDG_RUNTIME_DIR', 'XDG_SESSION_TYPE'],
    ['systemctl', '--user', 'restart', 'quickshell.service'],
  ]);
  assert.equal(result.calls[1].env.XDG_SESSION_TYPE, 'wayland');
});

test('incomplete Hyprland environment fails without falling back to i3', async t => {
  const f = await fixture(t);
  const result = f.run([], {
    HYPRLAND_INSTANCE_SIGNATURE: f.hyprland.signature,
    WAYLAND_DISPLAY: undefined,
    XDG_RUNTIME_DIR: f.hyprland.runtime,
  });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /incomplete Hyprland Wayland environment/);
  assert.deepEqual(result.calls, []);
});

test('bar selects the native workspace model for the active session', () => {
  const bar = fs.readFileSync(path.resolve(__dirname, '../Bar.qml'), 'utf8');
  const i3 = fs.readFileSync(path.resolve(__dirname, '../I3Adapter.qml'), 'utf8');
  const hypr = fs.readFileSync(path.resolve(__dirname, '../HyprlandAdapter.qml'), 'utf8');
  assert.doesNotMatch(bar, /^import Quickshell\.(I3|Hyprland)$/m);
  assert.doesNotMatch(i3, /^import Quickshell\.Hyprland$/m);
  assert.doesNotMatch(hypr, /^import Quickshell\.I3$/m);
  assert.match(bar, /module: root.hyprlandSession \? "HyprlandAdapter.qml" : "I3Adapter.qml"/);
  assert.match(i3, /^import Quickshell\.I3$/m);
  assert.match(i3, /function onConnected\(\)[\s\S]*?I3\.refreshWorkspaces\(\)/);
  assert.match(bar, /hyprlandSession: !!Quickshell\.env\("HYPRLAND_INSTANCE_SIGNATURE"\)/);
  assert.match(bar, /workspaceNumbers: \[1, 2, 3, 4, 5, 6, 7, 8, 9, 10\]/);
  assert.match(bar, /model: hostPanel\.width < 620 \? \[root\.focusedWorkspaceNumber\] : root\.workspaceNumbers/);
  assert.match(bar, /readonly property int focusedWorkspaceNumber/);
  assert.match(i3, /function workspaceFor\(number\)/);
  assert.match(i3, /function activateWorkspace\(number, workspace\)/);
  assert.match(hypr, /Hyprland\.dispatch\("workspace " \+ number\)/);
  assert.match(i3, /I3\.dispatch\("workspace " \+ number\)/);
  assert.match(hypr, /event\.name === "activespecial" \|\| event\.name === "activespecialv2"/);
  assert.match(bar, /readonly property bool occupied: !!workspace && root\.wm\.isOccupied\(workspace\)/);
  assert.match(hypr, /workspace\.toplevels\.values\.length > 0/);
  const arcade = fs.readFileSync(path.resolve(__dirname, '../ArcadeIndicator.qml'), 'utf8');
  assert.match(arcade, /property real mouthAngle: 0\.42/);
  assert.match(arcade, /id: biteAnimation/);
  const left = bar.slice(bar.indexOf('id: leftWidgets'), bar.indexOf('id: resizeModeContent'));
  // A separate popup bypasses i3's fullscreen stacking even when the dock is covered.
  assert.doesNotMatch(left, /PopupWindow\s*\{/);
  assert.match(left, /WorkspaceStrip \{\s+id: workspaceStrip[\s\S]*id: workspaceItem/);
  assert.match(left, /id: accountWidget[\s\S]*AccountAvatar \{[\s\S]*id: workspaceItem/);
  assert.equal(bar.match(/id: accountWidget/g)?.length, 1);
  assert.doesNotMatch(bar, /id: layoutWidget/);
});

test('bar keyboard shortcuts open pinned panels without making the bar focusable', () => {
  const quickshell = path.resolve(__dirname, '..');
  const bar = fs.readFileSync(path.join(quickshell, 'Bar.qml'), 'utf8');
  const i3 = fs.readFileSync(path.resolve(quickshell, '../i3/bindings.conf'), 'utf8');
  const hypr = fs.readFileSync(path.resolve(quickshell, '../hypr/keybindings.lua'), 'utf8');

  assert.match(bar, /focusable: false/);
  assert.match(bar, /function openCalendar\(\) \{ root\.openCalendarFromKeyboard\(\) \}/);
  assert.match(bar, /function focusedPanel\(\)/);
  assert.match(bar, /root\.panelsByScreen\[monitorName\]/);
  assert.match(bar, /panel\.openDateTime\(true\)/);
  assert.match(bar, /panel\.openConnectivity\(true\)/);
  assert.match(bar, /panel\.openAudioOutput\(true\)/);
  for (const [key, action] of [
    ['t', 'openCalendar'], ['w', 'openConnectivity'], ['v', 'openAudioOutput'], ['m', 'toggleDoNotDisturb'],
  ]) {
    assert.match(i3, new RegExp(`\\$mod\\+Ctrl\\+${key} exec --no-startup-id qs ipc call bar ${action}`));
    assert.ok(hypr.includes(`hl.bind(SUPER .. " + CTRL + ${key.toUpperCase()}", hl.dsp.exec_cmd("qs ipc call bar ${action}"))`));
  }
});

test('i3 explicitly runs the existing session startup helper', () => {
  const config = fs.readFileSync(path.resolve(__dirname, '../../i3/main.conf'), 'utf8');
  assert.match(config, /^\s*exec(?:_always)?\s+--no-startup-id\s+"\$HOME\/dotfiles\/linux\/config\/quickshell\/scripts\/quickshell --session-start"\s*$/m);
  assert.ok(fs.statSync(launcher).isFile());
  fs.accessSync(launcher, fs.constants.X_OK);
});
