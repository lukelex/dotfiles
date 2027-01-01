const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

const directory = path.resolve(__dirname, '../../system-settings');
// SOF0 header for the native metadata reader. The legacy command fixture
// returns the same dimensions by filename.
function jpeg(width, height) {
  const bytes = Buffer.alloc(64);
  bytes.set([0xff, 0xd8, 0xff, 0xc0, 0, 17, 8]);
  bytes.writeUInt16BE(height, 7);
  bytes.writeUInt16BE(width, 9);
  return bytes;
}
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'wallpaper-power-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, 'bin'));
  fs.mkdirSync(path.join(root, '.local/bin'), { recursive: true });
  for (const name of ['dayridge', 'dayridge-photos'])
    fs.symlinkSync(path.join(os.homedir(), '.local/bin', name), path.join(root, '.local/bin', name));
  fs.mkdirSync(path.join(root, 'dotfiles/linux'), { recursive: true });
  fs.writeFileSync(path.join(root, 'dotfiles/linux/variables.env'), 'LUCIDE_PATH=/icons\n');
  const file = path.join(root, 'preferences.json');
  const data = JSON.parse(fs.readFileSync(path.join(directory, 'preferences.json')));
  fs.writeFileSync(file, JSON.stringify(data));
  for (const name of ['xwallpaper', 'awww', 'notify-send']) {
    fs.writeFileSync(path.join(root, 'bin', name), `#!/bin/sh\nprintf '%s\\n' '${name}' "$@" >> "$HOME/actions"\n`, { mode: 0o755 });
  }
  fs.writeFileSync(path.join(root, 'bin/upower'), `#!/bin/sh
if [ "$1" = -e ]; then echo /battery/BAT0; else
  echo "state: $(cat "$HOME/state")"
  echo "percentage: $(cat "$HOME/charge")%"
fi
`, { mode: 0o755 });
  fs.writeFileSync(path.join(root, 'bin/busctl'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });
  const env = { ...process.env, HOME: root, XDG_CACHE_HOME: path.join(root, 'cache'),
    XDG_RUNTIME_DIR: root, DOTFILES_PREFERENCES: file, XDG_SESSION_TYPE: 'x11', PATH: `${root}/bin:/usr/bin:/bin` };
  env.XDG_DATA_HOME = path.join(root, 'data');
  env.QS_TEST_WALLPAPER = studio;
  delete env.DISPLAY;
  delete env.HYPRLAND_INSTANCE_SIGNATURE;
  const save = () => fs.writeFileSync(file, JSON.stringify(data));
  const binary = process.env.QS_TEST_RUST_BACKEND;
  const wallpaper = (...args) => spawnSync(binary || studio, binary ? ['wallpaper', ...args] : args, {env, encoding: 'utf8'});
  const run = (script, ...args) => spawnSync(binary || 'python3',
    [binary ? script.slice(0, -3) : path.join(directory, script), ...args], { env, encoding: 'utf8' });
  const actions = () => fs.existsSync(path.join(root, 'actions')) ? fs.readFileSync(path.join(root, 'actions'), 'utf8') : '';
  return { root, file, data, save, env, run, wallpaper, actions };
}

test('wallpaper folder writes normalize shell-escaped spaces and home paths', t => {
  const f = fixture(t);
  for (const command of ['set', 'patch']) {
    const folder = `${f.root}/SeaDrive/My\\ Libraries/My\\ Library/wallpapers`;
    const args = command === 'set'
      ? ['wallpaper.folder', JSON.stringify(folder)]
      : [JSON.stringify({ 'wallpaper.folder': folder })];
    const result = f.run('settings.py', command, ...args);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(JSON.parse(fs.readFileSync(f.file)).wallpaper.folder,
      '~/SeaDrive/My Libraries/My Library/wallpapers');
  }
  const result = f.run('settings.py', 'set', 'wallpaper.folder', JSON.stringify('~/images with spaces'));
  assert.equal(result.status, 0, result.stderr);
  assert.equal(JSON.parse(fs.readFileSync(f.file)).wallpaper.folder, '~/images with spaces');
});

test('SeaDrive login uses the last mirrored collection before the mount appears', t => {
  const f = fixture(t);
  f.env.XDG_DATA_HOME = path.join(f.root, 'data');
  f.data.wallpaper = { startupMode: 'random', folder: '~/SeaDrive/My Library/images' };
  f.save();
  const source = path.join(f.root, 'SeaDrive/My Library/images/nested');
  fs.mkdirSync(source, { recursive: true });
  fs.writeFileSync(path.join(source, 'one.JPG'), 'offline image');
  fs.writeFileSync(path.join(source, 'notes.txt'), 'ignore');
  const mirror = action => spawnSync(studio, [action],
    { env: f.env, encoding: 'utf8', timeout: 5000 });
  assert.equal(mirror('refresh').status, 0);
  const cached = mirror('path').stdout.trim();
  assert.deepEqual(fs.readdirSync(path.join(cached, 'nested')), ['one.JPG']);
  fs.unlinkSync(path.join(source, 'one.JPG'));
  fs.writeFileSync(path.join(source, 'replacement.png'), 'updated image');
  assert.equal(mirror('refresh').status, 0);
  assert.deepEqual(fs.readdirSync(path.join(cached, 'nested')), ['replacement.png']);
  fs.renameSync(path.join(f.root, 'SeaDrive'), path.join(f.root, 'unmounted'));
  const result = spawnSync(path.resolve(directory, '../../scripts/wallpaper'), ['startup'],
    { env: f.env, encoding: 'utf8', timeout: 5000 });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'updated image');
  for (const session of ['x11', 'wayland']) {
    const second = spawnSync(path.resolve(directory, '../../scripts/wallpaper'), ['startup'],
      { env: { ...f.env, XDG_SESSION_TYPE: session }, encoding: 'utf8', timeout: 5000 });
    assert.equal(second.status, 0, second.stderr);
    assert.match(f.actions(), session === 'x11' ? /xwallpaper/ : /awww/);
  }
});

test('login retries until the synced wallpaper folder appears and stops on success', t => {
  for (const session of ['x11', 'wayland']) {
    const f = fixture(t);
    f.data.wallpaper = { startupMode: 'random', folder: '~/synced' };
    f.save();
    fs.writeFileSync(path.join(f.root, 'wallpaper.png'), 'old');
    fs.writeFileSync(path.join(f.root, 'bin/sleep'), `#!/bin/sh
mkdir "$HOME/synced" || exit 1
printf new > "$HOME/synced/new.jpg"
`, { mode: 0o755 });
    const result = spawnSync(path.resolve(directory, '../../scripts/wallpaper'), ['startup'], {
      env: { ...f.env, XDG_SESSION_TYPE: session }, encoding: 'utf8', timeout: 5000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'new');
  }
});

test('wallpaper folder choices ignore non-images and startup restore uses the saved wallpaper', t => {
  const f = fixture(t);
  const folder = path.join(f.root, 'images with spaces');
  const nested = path.join(folder, 'landscapes', 'favorites', '2026');
  fs.mkdirSync(nested, { recursive: true });
  fs.writeFileSync(path.join(nested, 'one.jpg'), 'image bytes');
  fs.writeFileSync(path.join(nested, 'notes.txt'), 'not an image');
  f.data.wallpaper.folder = '~/images with spaces';
  f.save();
  assert.equal(f.wallpaper('startup').status, 0);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'image bytes');
  assert.match(f.actions(), /xwallpaper\n--zoom/);
  f.data.wallpaper.startupMode = 'restore';
  f.data.wallpaper.folder = '/does/not/exist';
  f.save();
  assert.equal(f.wallpaper('startup').status, 0);
  assert.notEqual(f.wallpaper('random').status, 0);
});

test('wallpaper file picker URLs decode safely and Wayland uses the existing native backend', t => {
  const f = fixture(t);
  const image = path.join(f.root, 'my photo.png');
  fs.writeFileSync(image, 'photo');
  f.env.XDG_SESSION_TYPE = 'wayland';
  const chosen = f.wallpaper('choose', `file://${image.replace(/ /g, '%20')}`);
  assert.equal(chosen.status, 0);
  assert.equal(chosen.stdout.trim(), image);
  assert.match(f.actions(), /awww\nimg/);
  assert.notEqual(f.wallpaper('choose', 'file://remote/photo.png').status, 0);
});

test('random wallpaper prefers images large enough and close to the active display aspect ratio', t => {
  const f = fixture(t);
  const folder = path.join(f.root, 'images');
  fs.mkdirSync(folder);
  const nested = path.join(folder, 'landscapes', 'ultrawide');
  fs.mkdirSync(nested, { recursive: true });
  fs.writeFileSync(path.join(nested, 'wide.jpg'), jpeg(3840, 1600));
  fs.writeFileSync(path.join(folder, 'small.jpg'), jpeg(1920, 800));
  fs.writeFileSync(path.join(folder, 'tall.jpg'), jpeg(3840, 2160));
  for (const name of ['bad.jpg', 'notes.txt']) {
    fs.writeFileSync(path.join(folder, name), name);
  }
  const monitors = '[{"width":1920,"height":1080,"focused":false},{"width":3440,"height":1440,"focused":true}]';
  fs.writeFileSync(path.join(f.root, 'bin/hyprctl'), `#!/bin/sh
echo '${monitors}'
`, { mode: 0o755 });
  fs.writeFileSync(path.join(f.root, 'bin/magick'), `#!/bin/sh
echo call >> "$HOME/identify-calls"
shift 4
status=0
for image do
  name=$(printf '%s' "$image" | sed 's/\\[0\\]$//')
  case "$image" in
    */wide.jpg\\[0\\]) printf '%s\\t3840 1600\\n' "$name" ;;
    */small.jpg\\[0\\]) printf '%s\\t1920 800\\n' "$name" ;;
    */tall.jpg\\[0\\]) printf '%s\\t3840 2160\\n' "$name" ;;
    */bad.jpg\\[0\\]) status=1 ;;
  esac
done
exit "$status"
`, { mode: 0o755 });
  f.env.XDG_SESSION_TYPE = 'wayland';
  const binary = process.env.QS_TEST_RUST_BACKEND;
  const selected = binary ? spawnSync('python3', ['-B', path.join(__dirname, '../backend/tests/hypr_socket.py'),
    binary, 'wallpaper', 'random', folder], { env: { ...f.env, FIXTURE_MONITORS: monitors }, encoding: 'utf8' })
    : f.wallpaper('random', folder);
  assert.equal(selected.status, 0);
  assert.equal(selected.stdout.trim(), path.join(nested, 'wide.jpg'));
  assert.deepEqual(fs.readFileSync(path.join(f.root, 'wallpaper.png')), jpeg(3840, 1600));
  const calls = path.join(f.root, 'identify-calls');
  assert.equal(fs.existsSync(calls), false);
  fs.unlinkSync(path.join(nested, 'wide.jpg'));
  fs.unlinkSync(path.join(folder, 'small.jpg'));
  fs.unlinkSync(path.join(folder, 'bad.jpg'));
  assert.equal(f.wallpaper('random', folder).status, 0);
  assert.deepEqual(fs.readFileSync(path.join(f.root, 'wallpaper.png')), jpeg(3840, 2160), 'falls back to all images');
});

test('random wallpaper uses the primary X11 monitor and falls back if resolution is unavailable', t => {
  const f = fixture(t);
  const folder = path.join(f.root, 'images');
  fs.mkdirSync(folder);
  fs.writeFileSync(path.join(folder, 'wide.jpg'), jpeg(3840, 1600));
  fs.writeFileSync(path.join(folder, 'normal.jpg'), jpeg(2560, 1440));
  fs.writeFileSync(path.join(f.root, 'bin/xrandr'), `#!/bin/sh
echo 'HDMI-1 connected 3440x1440+0+0'
echo 'eDP-1 connected primary 1920x1080+3440+0'
`, { mode: 0o755 });
  fs.writeFileSync(path.join(f.root, 'bin/magick'), `#!/bin/sh
shift 4
for image do
  name=$(printf '%s' "$image" | sed 's/\\[0\\]$//')
  case "$image" in
    */wide.jpg\\[0\\]) printf '%s\\t3840 1600\\n' "$name" ;;
    */normal.jpg\\[0\\]) printf '%s\\t2560 1440\\n' "$name" ;;
  esac
done
`, { mode: 0o755 });
  assert.equal(f.wallpaper('random', folder).status, 0);
  assert.deepEqual(fs.readFileSync(path.join(f.root, 'wallpaper.png')), jpeg(2560, 1440));
  fs.unlinkSync(path.join(f.root, 'bin/xrandr'));
  assert.equal(f.wallpaper('random', folder).status, 0);
  assert.deepEqual(fs.readFileSync(path.join(f.root, 'wallpaper.png')), jpeg(3840, 1600), 'tries remaining images if the matching one is current');
  fs.unlinkSync(path.join(folder, 'wide.jpg'));
  assert.equal(f.wallpaper('random', folder).status, 0);
  assert.deepEqual(fs.readFileSync(path.join(f.root, 'wallpaper.png')), jpeg(2560, 1440));
});

test('random wallpaper never reapplies the current image, even from a duplicate file', t => {
  const f = fixture(t);
  const folder = path.join(f.root, 'images');
  fs.mkdirSync(path.join(folder, 'nested'), { recursive: true });
  fs.writeFileSync(path.join(folder, 'original.jpg'), 'current image');
  fs.writeFileSync(path.join(folder, 'nested', 'duplicate.jpg'), 'current image');
  fs.writeFileSync(path.join(folder, 'different.jpg'), 'new image');
  assert.equal(f.wallpaper('choose', path.join(folder, 'original.jpg')).status, 0);
  assert.equal(f.wallpaper('random', folder).status, 0);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'new image');
  fs.unlinkSync(path.join(folder, 'different.jpg'));
  const actions = f.actions();
  const result = f.wallpaper('random', folder);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'current image');
  assert.notEqual(f.actions(), actions);
  const applied = f.actions();
  const noAlternative = f.wallpaper('random', folder);
  assert.notEqual(noAlternative.status, 0);
  assert.match(noAlternative.stderr, /No different wallpaper/);
  assert.equal(f.actions(), applied, 'no wallpaper backend call for identical images');
});

function battery(f, ...args) {
  const binary = process.env.QS_TEST_RUST_BACKEND;
  const options = { env: f.env, encoding: 'utf8' };
  if (!binary) return spawnSync('bash', [path.resolve(__dirname, '../scripts/battery'), ...args], options);
  if (args[0] === 'warn')
    args.push(...['state', 'charge'].map(key => fs.readFileSync(path.join(f.root, key), 'utf8')));
  return spawnSync('python3', ['-B', path.resolve(__dirname, '../backend/tests/notifications.py'), binary, 'battery', ...args], options);
}

test('power transitions and charging resets do not depend on readable warning preferences', t => {
  const f = fixture(t);
  const run = (...args) => battery(f, ...args);
  fs.unlinkSync(f.file);
  assert.equal(run('power', 'unplugged', '72').status, 0);
  assert.match(f.actions(), /Running on battery\n72% remaining/);
  const marker = path.join(f.env.XDG_CACHE_HOME, 'battery-low-notified');
  fs.mkdirSync(f.env.XDG_CACHE_HOME);
  fs.writeFileSync(marker, '');
  fs.writeFileSync(path.join(f.root, 'charge'), '15');
  fs.writeFileSync(path.join(f.root, 'state'), 'charging');
  assert.equal(run('warn').status, 0);
  assert.equal(fs.existsSync(marker), false);
  fs.writeFileSync(path.join(f.root, 'state'), 'discharging');
  assert.notEqual(run('warn').status, 0);
  assert.doesNotMatch(f.actions(), /Battery (low|critical)/);
});

test('incomplete battery samples neither rearm warnings nor report an empty battery', t => {
  const f = fixture(t);
  const marker = path.join(f.env.XDG_CACHE_HOME, 'battery-low-notified');
  fs.mkdirSync(f.env.XDG_CACHE_HOME);
  fs.writeFileSync(marker, '');
  for (const [state, charge] of [['unknown', '20'], ['discharging', ''], ['discharging', '101']]) {
    fs.writeFileSync(path.join(f.root, 'state'), state);
    fs.writeFileSync(path.join(f.root, 'charge'), charge);
    battery(f, 'warn');
    assert.equal(fs.existsSync(marker), true);
    assert.equal(f.actions(), '');
  }
});

test('battery preferences suppress individual levels and retain once-per-episode markers', t => {
  const f = fixture(t);
  f.data.power = { lowWarningEnabled: true, lowThreshold: 25, criticalWarningEnabled: true,
    criticalThreshold: 20, urgentWarningEnabled: false, urgentThreshold: 10, finalWarningEnabled: true, finalThreshold: 5 };
  f.save();
  const warn = (charge, state = 'discharging') => {
    fs.writeFileSync(path.join(f.root, 'charge'), String(charge));
    fs.writeFileSync(path.join(f.root, 'state'), state);
    const result = battery(f, 'warn');
    assert.equal(result.status, 0, result.stderr);
  };
  const count = () => f.actions().split('\n').filter(line => line === (process.env.QS_TEST_RUST_BACKEND ? 'Notify' : 'notify-send')).length;
  warn(25); warn(24.5);
  assert.equal(count(), 1);
  warn(20); warn(20); warn(10);
  assert.equal(count(), 2, 'disabled urgent warning does not fire');
  warn(5); warn(5);
  assert.equal(count(), 3);
  warn(50, 'charging'); warn(20);
  assert.equal(count(), 4, 'charging rearms discharge warnings');
  f.data.power.criticalWarningEnabled = false;
  f.data.power.finalWarningEnabled = false;
  f.data.power.lowWarningEnabled = false;
  f.save();
  warn(50, 'charging'); warn(5);
  assert.equal(count(), 4, 'all warning levels can be disabled');
});

test('policy validation rejects inverted battery thresholds and invalid Wi-Fi hysteresis atomically', t => {
  const f = fixture(t);
  const original = fs.readFileSync(f.file, 'utf8');
  for (const [key, value] of [['power.finalThreshold', 20], ['connectivity.recoveryThreshold', 20],
    ['connectivity.minimumImprovement', 0], ['wallpaper.startupMode', 'slideshow']]) {
    assert.notEqual(f.run('settings.py', 'set', key, JSON.stringify(value)).status, 0);
    assert.equal(fs.readFileSync(f.file, 'utf8'), original);
  }
});

test('failed wallpaper backend preserves the previously saved image', t => {
  const f = fixture(t);
  fs.writeFileSync(path.join(f.root, 'wallpaper.png'), 'previous');
  const candidate = path.join(f.root, 'candidate.jpg');
  fs.writeFileSync(candidate, 'candidate');
  fs.writeFileSync(path.join(f.root, 'bin/xwallpaper'), '#!/bin/sh\necho "Image rejected" >&2\nexit 1\n', { mode: 0o755 });
  assert.notEqual(f.wallpaper('choose', candidate).status, 0);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'previous');
});

test('offline storage protects a complete collection and remembers local choices', t => {
  const f = fixture(t);
  f.env.XDG_DATA_HOME = path.join(f.root, 'data');
  const folder = path.join(f.root, 'remote');
  fs.mkdirSync(folder);
  f.data.wallpaper.folder = folder;
  f.save();
  const mirror = (action, value = '', source = folder) => spawnSync(studio,
    [action, source, String(value)],
    { env: f.env, encoding: 'utf8', timeout: 5000 });
  const read = (action, value) => {
    const result = mirror(action, value);
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout.trim().split('\n').at(-1));
  };
  assert.equal(read('status').enabled, false);
  assert.equal(read('enabled', 1).enabled, true);
  assert.equal(read('minutes', 15).minutes, 15);
  assert.notEqual(mirror('minutes', -1).status, 0);
  const file = path.join(folder, 'first.jpg');
  fs.writeFileSync(file, 'saved');
  const state = read('sync');
  assert.equal(state.bytes, 5);
  assert.equal(state.images.length, 1);
  assert.deepEqual(read('favorite', state.images[0]).favorites, state.images);
  assert.deepEqual(read('favorite', state.images[0]).favorites, []);
  fs.writeFileSync(file, '');
  fs.writeFileSync(path.join(folder, 'other.png'), 'another');
  assert.notEqual(mirror('sync').status, 0);
  assert.equal(fs.readFileSync(new URL(state.images[0]), 'utf8'), 'saved');
  assert.equal(read('status').images.length, 1);
  fs.writeFileSync(file, 'fresh');
  fs.utimesSync(new URL(state.url), 1, 1);
  assert.equal(read('sync').count, 2);
  assert.equal(fs.readFileSync(new URL(state.images[0]), 'utf8'), 'fresh');
  read('limit', 256);
  fs.truncateSync(file, 257 * 1024 * 1024);
  assert.match(mirror('sync').stderr, /storage limit/);
  assert.notEqual(mirror('clear', '', '/different').status, 0);
  assert.equal(read('status').count, 2);
  assert.equal(read('clear').url, undefined);
  assert.ok(fs.existsSync(file));
});

function collectionFixture(t) {
  const f = fixture(t);
  if (!fs.existsSync('/usr/bin/magick') && fs.existsSync('/usr/bin/convert')) {
    fs.writeFileSync(path.join(f.root, 'bin/magick'), '#!/bin/sh\nif [ "$1" = identify ]; then shift; exec identify "$@"; fi\nexec convert "$@"\n', {mode: 0o755});
  }
  f.env.XDG_DATA_HOME = path.join(f.root, 'data');
  const folder = path.join(f.root, 'photos');
  fs.mkdirSync(path.join(folder, 'nested'), { recursive: true });
  f.data.wallpaper.folder = folder;
  f.save();
  const call = (...args) => spawnSync(studio, args,
    { env: f.env, encoding: 'utf8', timeout: 10000 });
  const mirror = (command, ...args) => {
    const result = call(command, folder, ...args);
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout.trim().split('\n').at(-1));
  };
  const shuffle = (...args) => call('random', '--remember', '--collection', folder, ...args);
  return { ...f, folder, call, mirror, shuffle };
}

test('nested collection, thumbnail reuse and invalidation, offline identity and exclusions', t => {
  const f = collectionFixture(t);
  const image = path.join(f.folder, 'nested', 'a #1.png');
  function paint(color) {
    const made = spawnSync('magick', ['-size', '640x400', 'xc:' + color, image], {env: f.env});
    assert.equal(made.status, 0, made.stderr?.toString());
  }
  paint('blue');
  const [record] = f.mirror('browse', 'source').rows;
  assert.match(record.url, /nested\/a%20%231.png$/);
  const thumb = f.mirror('thumbnails', record.url);
  assert.equal(thumb.size, '640 × 400');
  assert.ok(fs.existsSync(new URL(thumb.url)));
  assert.deepEqual(f.mirror('thumbnails', record.url), thumb);
  paint('red');
  assert.notEqual(f.mirror('thumbnails', record.url).url, thumb.url);
  f.mirror('favorite', record.url);
  f.mirror('enabled', 1);
  const copy = f.mirror('sync');
  assert.deepEqual(copy.favorites, copy.images);
  f.mirror('exclude', copy.images[0]);
  assert.deepEqual(f.mirror('enabled', 0).excluded, [record.url]);
  assert.equal(f.shuffle().status, 1);
  assert.deepEqual(f.mirror('exclude', record.url).excluded, []);
  assert.deepEqual(f.mirror('favorite', copy.images[0]).favorites, []);
  fs.rmSync(f.folder, { recursive: true });
  assert.notEqual(f.call('browse', f.folder, 'source').status, 0);
});

test('rotation cycles through eligible favorites, persists pause and defers fullscreen', t => {
  const f = collectionFixture(t);
  for (const name of ['a', 'b', 'c', 'd', 'e']) {
    const image = path.join(f.folder, name + '.png');
    fs.writeFileSync(image, name);
    if (name !== 'e') f.mirror('favorite', image);
    if (name === 'd') f.mirror('exclude', image);
  }
  f.mirror('favoritesOnly', '1');
  const read = () => {
    const result = f.shuffle();
    assert.equal(result.status, 0, result.stderr);
    return fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8');
  };
  const first = [read(), read(), read()];
  assert.deepEqual([...first].sort(), ['a', 'b', 'c']);
  const second = [read(), read(), read()];
  assert.notEqual(first.at(-1), second[0]);
  assert.deepEqual([...second].sort(), ['a', 'b', 'c']);
  assert.equal(f.mirror('pause', 'indefinite').pausedUntil, -1);
  assert.ok(f.mirror('pause', 'hour').pausedUntil > Date.now() / 1000);
  assert.equal(f.mirror('pause', 'resume').pausedUntil, 0);
  assert.equal(f.mirror('interval', '["DP-1",30]').intervals['DP-1'], 30);
  assert.deepEqual(f.mirror('interval', '["DP-1",0]').intervals, {});
  const before = f.actions();
  for (const [session, tool, result] of [
    ['x11', 'i3-msg', '{"nodes":[{"focused":true,"fullscreen_mode":1}]}'],
    ['wayland', 'hyprctl', '[{"focusHistoryID":0,"fullscreen":2}]']
  ]) {
    f.env.XDG_SESSION_TYPE = session;
    fs.writeFileSync(path.join(f.root, 'bin', tool), `#!/bin/sh\necho '${result}'\n`, {mode: 0o755});
    assert.equal(f.shuffle('--skip-fullscreen').status, 3);
    assert.equal(f.actions(), before);
  }
});

const studio = process.env.QS_TEST_WALLPAPER || path.join(process.env.QS_TEST_RUST_BACKEND
  ? path.dirname(process.env.QS_TEST_RUST_BACKEND)
  : path.resolve(__dirname, '../backend/target/release'), 'qs-wallpaper');
test('installed Dayridge exposes the desktop scenes and featured thumbnails', t => {
  const f = fixture(t);
  const read = (...args) => {
    const result = f.wallpaper(...args);
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  };
  const catalogue = read('scenes', '--json');
  assert.equal(catalogue.version, 1);
  assert.deepEqual(catalogue.scenes.map(s => s.id === 'alpine-lake' ? '' : `scene:${s.id}`),
    read('status').daylightScenes);
  const featured = catalogue.scenes.find(s => s.featured);
  const result = read('thumbnails', '--json', '--scene', featured.id);
  assert.equal(result.thumbnails[0].id, featured.id);
  assert.ok(fs.existsSync(result.thumbnails[0].path));
});

test('additional sources, collection membership and schedule choices stay local', t => {
  const f = collectionFixture(t);
  const extra = path.join(f.root, 'other');
  fs.mkdirSync(extra);
  const image = path.join(extra, 'flowers.png');
  const first = path.join(f.folder, 'lake.jpg');
  fs.writeFileSync(first, 'lake');
  fs.writeFileSync(image, 'flowers');
  const preferences = fs.readFileSync(f.file, 'utf8');
  f.mirror('addFolder', extra);
  assert.equal(f.mirror('browse', 'source').rows.length, 2);
  assert.notEqual(f.call('addFolder', f.folder, f.folder).status, 0);
  const edit = (action, key, value = '') => f.mirror(action, JSON.stringify([key, value]));
  edit('createAlbum', 'Nature');
  assert.equal(edit('membership', 'Nature', image).albums.Nature.length, 1);
  edit('shuffleAlbum', 'Nature');
  assert.equal(f.shuffle().status, 0);
  assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'flowers');
  assert.notEqual(f.call('removeAlbum', f.folder, '["Nature",""]').status, 0);
  edit('shuffleAlbum', '');
  edit('removeAlbum', 'Nature');
  assert.equal(fs.readFileSync(image, 'utf8'), 'flowers');
  f.mirror('removeFolder', extra);
  assert.equal(f.mirror('browse', 'source').rows.length, 1);
  assert.equal(f.mirror('density', 2).density, 2);
  assert.notEqual(f.call('mode', f.folder, 'appearance').status, 0);
  edit('rule', 'light', image);
  edit('rule', 'dark', first);
  assert.equal(f.mirror('mode', 'appearance').mode, 'appearance');
  assert.notEqual(f.call('rule', f.folder, JSON.stringify(['25:99', image])).status, 0);
  edit('rule', '07:15', first);
  assert.equal(f.mirror('mode', 'time').mode, 'time');
  assert.equal(fs.readFileSync(f.file, 'utf8'), preferences);
});

function renderFixture(t) {
  const f = collectionFixture(t);
  const image = path.join(f.folder, 'two colors.png');
  const magick = (...args) => {
    const result = spawnSync('magick', args, { env: f.env, encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  magick('-size', '80x80', 'xc:red', 'xc:blue', '+append', image);
  const frame = {mode: 'crop', width: 80, height: 80, x: 1, y: 0.5, zoom: 1.5};
  const choose = (options, ...args) => f.call('choose', image, '--remember',
    '--position', 'fill', '--frame', JSON.stringify(options), ...args);
  const color = file => magick(file, '-format', '%w %h %[fx:p{40,40}.r] %[fx:p{40,40}.b]', 'info:');
  return { ...f, image, frame, choose, color };
}

test('daylight groups physical modes and restores native frames alongside overrides', t => {
  const f = renderFixture(t);
  f.env.XDG_SESSION_TYPE = 'wayland';
  const displays = ['A','B','C','D'].map(name => ({name, width: 320, height: 90}));
  const modes = displays.map(d => d.name === 'A' ? d : {...d, width: 160, transform: 1});
  fs.writeFileSync(path.join(f.root, 'bin/hyprctl'), `#!/bin/sh\necho '${JSON.stringify(modes)}'\n`, {mode: 0o755});
  const run = (...args) => {
    const result = f.call(...args);
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  run('choose', f.image, '--output', 'D', '--position', 'center');
  const result = JSON.parse(run('daylight', JSON.stringify({
    time: 1718971200000, latitude: 55, longitude: 12, source: 'scene:anse',
    scheduled: true, preview: false, displays: displays.slice(0, 3)
  })));
  assert.deepEqual(result.native, {B: 1, C: 1});
  run('choose', result.url, '--scheduled', '--native-frames', JSON.stringify(result.native));
  const layout = {position: 'fill', outputs: {D: 'center'}, native: result.native};
  assert.deepEqual(f.mirror('status').layout, layout);
  const variant = path.join(f.env.XDG_DATA_HOME, 'wallpaper-displays/daylight-1.png');
  const dimensions = file => {
    const png = fs.readFileSync(file);
    return [png.readUInt32BE(16), png.readUInt32BE(20)];
  };
  assert.deepEqual(dimensions(variant), [90, 160]);
  assert.deepEqual(dimensions(path.join(f.root, 'wallpaper.png')), [320, 90]);
  const before = f.actions();
  run('restore');
  assert.match(f.actions().slice(before.length), /daylight-1\.png/);
  run('choose', f.image, '--position', 'fit', '--remember');
  assert.ok(!fs.existsSync(variant));
  run('previous');
  assert.deepEqual(f.mirror('status').layout, layout);
  assert.deepEqual(dimensions(variant), [90, 160]);
});

test('weather weighting is opt-in and survives disabling midnight shuffle', t => {
  const f = collectionFixture(t);
  assert.equal(f.mirror('status').landscapeWeather, false);
  f.mirror('landscapeShuffle', '1');
  f.mirror('landscapeWeather', '1');
  assert.notEqual(f.call('landscapeWeather', f.folder, 'invalid').status, 0);
  f.mirror('landscapeShuffle', '0');
  const state = f.mirror('status');
  assert.equal(state.landscapeWeather, true);
  assert.equal(state.landscapeShuffle, false);
  assert.ok(!state.dynamicWeather);
  assert.equal(f.mirror('landscapeWeather', '0').landscapeWeather, false);
});

test('midnight collection validates exclusions and favorites together', t => {
  const f = collectionFixture(t);
  const initial = f.mirror('status');
  assert.equal(initial.landscapeCollection, '');
  const tropical = initial.landscapeCollections.find(([name]) => name === 'Tropical')[1];
  const choose = (id, choice) => f.mirror('landscapeChoice', JSON.stringify([id, choice]));
  f.mirror('landscapeCollection', 'Tropical');
  choose(tropical[0], 'favorite');
  choose('scene:fuji', 'favorite');
  assert.notEqual(f.call('landscapeFavoritesOnly', f.folder, '1').status, 0);
  choose(tropical[1], 'favorite');
  f.mirror('landscapeFavoritesOnly', '1');
  assert.notEqual(f.call('landscapeCollection', f.folder, 'Mountains').status, 0);
  assert.notEqual(f.call('landscapeChoice', f.folder, JSON.stringify([tropical[0], 'exclude'])).status, 0);
  assert.equal(f.mirror('status').landscapeCollection, 'Tropical');
  assert.equal(f.mirror('landscapeCollection', '').landscapeCollection, '');
});

test('ambient transitions persist and apply only to scheduled daylight frames', t => {
  const f = renderFixture(t);
  assert.ok(!f.mirror('status').ambientTransitions);
  f.mirror('ambientTransitions', '1');
  assert.equal(f.mirror('status').ambientTransitions, true);
  const frame = path.join(f.env.XDG_CACHE_HOME, 'qs-daylight', 'frame.png');
  fs.mkdirSync(path.dirname(frame), { recursive: true });
  fs.copyFileSync(f.image, frame);
  f.env.XDG_SESSION_TYPE = 'wayland';
  for (const [image, flag, expected] of [
    [frame, '--ambient', /fade\n--transition-duration\n6\n--transition-fps\n12/],
    [frame, '--no-transition', /--transition-type\nnone/],
    [f.image, '--ambient', /--transition-type\nwipe/]
  ]) {
    const previous = f.actions();
    const result = f.call('choose', image, '--scheduled', flag);
    assert.equal(result.status, 0, result.stderr);
    assert.match(f.actions().slice(previous.length), expected);
  }
  f.mirror('ambientTransitions', '0');
  assert.equal(f.mirror('status').ambientTransitions, false);
});

test('framing is non-destructive and remembers zoom; both fit backgrounds render', t => {
  const f = renderFixture(t);
  const shared = path.join(f.root, 'wallpaper.png');
  const original = fs.readFileSync(f.image);
  const [row] = f.mirror('browse', 'source').rows;
  const sizes = spawnSync(studio, ['dimensions', row.url], {env: f.env, encoding: 'utf8'});
  assert.deepEqual(JSON.parse(sizes.stdout)[row.url], [160, 80]);
  assert.equal(f.choose(f.frame).status, 0);
  assert.equal(f.color(shared), '80 80 0 1');
  assert.deepEqual(f.mirror('status').frames[row.url][''], f.frame);
  assert.notEqual(f.choose({...f.frame, zoom: 9}).status, 0);
  assert.equal(f.color(shared), '80 80 0 1');
  assert.equal(f.choose({...f.frame, x: 0}).status, 0);
  assert.equal(f.color(shared), '80 80 1 0');
  for (const mode of ['blur', 'color']) {
    const frame = {...f.frame, mode};
    const preview = spawnSync(studio, ['padding', row.url, JSON.stringify(frame)], {env: f.env, encoding: 'utf8'});
    assert.equal(preview.status, 0, preview.stderr);
    const previewFile = new URL(preview.stdout.trim());
    assert.ok(fs.existsSync(previewFile));
    assert.equal(f.choose(frame).status, 0);
    assert.deepEqual(fs.readFileSync(shared), fs.readFileSync(previewFile));
  }
  assert.deepEqual(fs.readFileSync(f.image), original);
});

for (const session of ['x11', 'wayland']) {
  test(`panorama honors negative offsets and undo restores the previous layout (${session})`, t => {
    const f = renderFixture(t);
    f.env.XDG_SESSION_TYPE = session;
    const screens = [{name: 'DP-2', x: 0, y: 0, width: 80, height: 80},
      {name: 'DP-1', x: -80, y: 0, width: 80, height: 80}];
    const tool = session === 'x11' ? 'xrandr' : 'hyprctl';
    const answer = session === 'x11' ? 'DP-1 connected 80x80+0+0\nDP-2 connected 80x80+80+0' : JSON.stringify(screens);
    fs.writeFileSync(path.join(f.root, 'bin', tool), `#!/bin/sh\necho '${answer}'\n`, {mode: 0o755});
    assert.equal(f.choose(f.frame).status, 0);
    const span = {...f.frame, width: 160, zoom: 1};
    assert.notEqual(f.choose(span, '--span', JSON.stringify(screens.slice(1))).status, 0);
    const applied = f.choose(span, '--span', JSON.stringify(screens));
    assert.equal(applied.status, 0, applied.stderr);
    const saved = f.mirror('status');
    const inspect = key => f.color(decodeURIComponent(new URL(saved.previews[key]).pathname));
    assert.equal(inspect('DP-1'), '80 80 1 0');
    assert.equal(inspect('DP-2'), '80 80 0 1');
    const scheduled = f.call('choose', f.image, '--scheduled', '--remember');
    assert.equal(scheduled.status, 0, scheduled.stderr);
    assert.deepEqual(f.mirror('status').layout.outputs, saved.layout.outputs);
    assert.equal(f.call('previous').status, 0);
    assert.equal(f.mirror('status').layout.outputs['DP-1'], 'fill');
    assert.equal(f.choose(f.frame).status, 0);
    assert.deepEqual(f.mirror('status').layout.outputs, {});
    assert.equal(f.call('previous').status, 0);
    assert.equal(inspect('DP-1'), '80 80 1 0');
  });
}

for (const session of ['wayland', 'x11']) {
  test(`display assignments survive restore and clear on shared apply (${session})`, t => {
    const f = fixture(t);
    f.env.XDG_DATA_HOME = path.join(f.root, 'data');
    f.env.XDG_SESSION_TYPE = session;
    for (const [name, text] of [['hyprctl', '[{"name":"DP-1"},{"name":"DP-2"}]'],
      ['xrandr', 'DP-1 connected primary 1280x720+0+0\nDP-2 connected 1280x720+1280+0']]) {
      fs.writeFileSync(path.join(f.root, 'bin', name), `#!/bin/sh\necho '${text}'\n`, { mode: 0o755 });
    }
    const image = path.join(f.root, 'picture.png');
    const apply = (...args) => spawnSync(studio, ['choose', image, ...args],
      { env: f.env, encoding: 'utf8' });
    fs.writeFileSync(image, 'shared');
    assert.equal(apply('--position', 'fit').status, 0);
    fs.writeFileSync(image, 'individual');
    assert.equal(apply('--output', 'DP-2', '--position', 'center').status, 0);
    assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'shared');
    assert.notEqual(apply('--output', 'DP-3').status, 0);
    fs.writeFileSync(path.join(f.root, 'actions'), '');
    const restore = spawnSync(path.resolve(directory, '../../scripts/wallpaper'), ['load'], { env: f.env });
    assert.equal(restore.status, 0, restore.stderr.toString());
    assert.match(f.actions(), session === 'wayland' ? /DP-1\s+--resize\s+fit[^]*DP-2\s+--resize\s+no/ : /DP-1\s+--maximize[^]*DP-2\s+--center/);
    assert.equal(apply('--position', 'stretch', '--remember').status, 0);
    const dir = path.join(f.env.XDG_DATA_HOME, 'wallpaper-displays');
    assert.equal(fs.readdirSync(dir).filter(name => name.endsWith('.png')).length, 0);
    const previous = () => spawnSync(studio, ['previous'],
      { env: f.env, encoding: 'utf8' });
    assert.equal(previous().status, 0);
    assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir, 'layout.json'))),
      { position: 'fit', outputs: { 'DP-2': 'center' } });
    assert.equal(fs.readFileSync(path.join(f.root, 'wallpaper.png'), 'utf8'), 'shared');
    assert.equal(fs.readFileSync(path.join(dir, fs.readdirSync(dir).find(name => name.endsWith('.png'))), 'utf8'), 'individual');
    assert.equal(apply('--position', 'fill').status, 0);
    assert.notEqual(previous().status, 0);
    assert.equal(fs.existsSync(path.join(dir, 'layout.json')), false);
  });
}
