// Run with `xvfb-run -a node tests/greeter-session.cjs STAGED_GREETER`.
// Exercise Quickshell's real greetd binding. Never execute the requested client.
const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');

const lab = fs.mkdtempSync('/tmp/qs-login-');
const socket = path.join(lab, 'greetd.sock');
const directory = path.join(lab, 'greeter');
const cage = process.argv[3] === '--cage';
const layouts = cage && process.argv.includes('--layouts');
const audio = process.argv.includes('--audio');
assert.ok(process.env.XAUTHORITY && process.env.XAUTHORITY.includes('xvfb-run'),
  'Use a private xvfb-run display');
fs.cpSync(process.argv[2], directory, { recursive: true });
const history = path.join(lab, 'desktop');
const shell = path.join(directory, 'greeter.qml');
const account = path.join(lab, 'account');
const automatic = !cage && !audio;
fs.writeFileSync(shell, fs.readFileSync(shell, 'utf8')
  .replace('/var/lib/dotfiles-greeter/desktop', history)
  .replace('/var/lib/dotfiles-greeter/account', account)
  .replace('[window.helper, "accounts"]', '["printf", "demo\\\\nsecond\\\\n"]'));
if (cage) fs.writeFileSync(history, 'i3');
if (layouts) {
  fs.writeFileSync(shell, fs.readFileSync(shell, 'utf8').replace('id: login',
    `id: login
      FileView { id: switched; path: "${lab}/switched"; blockWrites: true; printErrors: false }
      property bool sawMac: false
      onKeyboardLayoutChanged: {
        if (keyboardLayout.includes("Macintosh")) sawMac = true
        if (sawMac && keyboardLayout.includes("English (US)")) switched.setText("US")
      }`));
}
const choices = path.join(directory, 'greeter/Sessions.js');
fs.writeFileSync(choices, fs.readFileSync(choices, 'utf8').replace(/^var available = .*$/m,
  'var available = ["i3","debug","start-hyprland"]'));
const env = {
  HOME: lab, XDG_RUNTIME_DIR: lab, GREETD_SOCK: socket,
  DISPLAY: process.env.DISPLAY, XAUTHORITY: process.env.XAUTHORITY, PATH: process.env.PATH,
  LD_LIBRARY_PATH: process.env.LD_LIBRARY_PATH || '', QT_QPA_PLATFORM: 'xcb',
  LANG: 'C.UTF-8', WLR_XWAYLAND: process.env.WLR_XWAYLAND || '/usr/bin/Xwayland',
  QT_QUICK_BACKEND: 'software', DBUS_SYSTEM_BUS_ADDRESS: 'unix:path=/nonexistent',
};
let child;
if (automatic) env.GREETER_USER = 'demo';
const services = [];
let step = 0;
function keys(...names) {
  execFileSync('xdotool', ['key', ...names], { env });
}
const server = net.createServer(stream => {
  let buffer = Buffer.alloc(0);
  function reply(data) {
    const body = Buffer.from(JSON.stringify(data));
    const size = Buffer.alloc(4);
    size.writeUInt32LE(body.length);
    stream.write(Buffer.concat([size, body]));
  }
  stream.on('data', chunk => {
    buffer = Buffer.concat([buffer, chunk]);
    while (buffer.length >= 4) {
      const end = buffer.readUInt32LE() + 4;
      if (buffer.length < end) return;
      const request = JSON.parse(buffer.subarray(4, end));
      buffer = buffer.subarray(end);
      if (request.type === 'create_session') {
        assert.equal(request.username, 'demo');
        // Start typing before PAM issues its first hidden prompt.
        setTimeout(() => keys('a'), 80);
        setTimeout(() => reply({ type: 'auth_message', auth_message_type: 'secret', auth_message: 'Password:' }), 200);
        setTimeout(() => keys('b', 'c', step === 0 ? 'Escape' : 'Return'), 400);
      } else if (request.type === 'cancel_session') {
        reply(step === 2
          ? { type: 'error', error_type: 'error', description: 'Session already closed' }
          : { type: 'success' });
        if (step === 0) {
          step++;
          setTimeout(() => keys('F2', 'F2', 'd', 'e', 'm', 'o', 'Return'), 400);
        }
      } else if (request.type === 'post_auth_message_response') {
        assert.equal(request.response, 'abc');
        if (step === 1) {
          step++;
          reply({ type: 'error', error_type: 'auth_error', description: 'Rejected' });
          setTimeout(() => keys('Return'), 500);
        } else reply({ type: 'success' });
      } else {
        assert.equal(step, 2);
        assert.equal(request.type, 'start_session');
        assert.ok(!fs.existsSync(account));
        if (cage) assert.equal(fs.readFileSync(history, 'utf8'), 'i3');
        else assert.ok(!fs.existsSync(history));
        assert.deepEqual(request.cmd, ['/usr/bin/start-hyprland']);
        assert.deepEqual(request.env, ['XDG_SESSION_TYPE=wayland', 'XDG_CURRENT_DESKTOP=Hyprland', 'XDG_SESSION_DESKTOP=Hyprland']);
        step++;
        reply({ type: 'success' });
        server.close();
      }
    }
  });
});
process.on('exit', () => {
  child?.kill();
  services.forEach(service => service.kill());
  fs.rmSync(lab, { recursive: true, force: true });
});
server.listen(socket, () => {
  if (audio) {
    // A private runtime and bus keep test keys away from the desktop sink.
    env.DBUS_SESSION_BUS_ADDRESS = `unix:path=${lab}/bus`;
    const config = path.join(lab, '.config/wireplumber/wireplumber.conf.d');
    fs.mkdirSync(config, { recursive: true });
    fs.writeFileSync(path.join(config, 'test.conf'), `wireplumber.profiles = {
      main = { monitor.alsa = disabled monitor.alsa-midi = disabled monitor.bluez = disabled
               monitor.v4l2 = disabled monitor.libcamera = disabled }
    }`);
    for (const [name, ...args] of [
      ['dbus-daemon', '--session', '--nofork', `--address=${env.DBUS_SESSION_BUS_ADDRESS}`],
      ['pipewire'], ['wireplumber'],
    ]) {
      const service = spawn(name, args, { env, stdio: 'ignore' });
      service.unref();
      services.push(service);
    }
    const run = (name, ...args) => execFileSync(name, args, { env, encoding: 'utf8', timeout: 1500 }).trim();
    const level = () => run('wpctl', 'get-volume', '@DEFAULT_AUDIO_SINK@');
    setTimeout(() => run('pw-cli', 'create-node', 'adapter',
      '{ factory.name=support.null-audio-sink node.name=test-output media.class=Audio/Sink object.linger=true audio.position=[FL FR] }'), 600);
    setTimeout(() => run('wpctl', 'set-volume', '@DEFAULT_AUDIO_SINK@', '0.50'), 1300);
    setTimeout(() => {
      assert.equal(level(), 'Volume: 0.50');
      keys('XF86AudioRaiseVolume');
    }, 2200);
    setTimeout(() => {
      assert.equal(level(), 'Volume: 0.55');
      keys('XF86AudioMute');
    }, 2550);
    setTimeout(() => {
      assert.equal(level(), 'Volume: 0.55 [MUTED]');
      console.log('Private PipeWire volume and mute passed');
    }, 2900);
  }
  const command = ['qs', '-p', path.join(directory, 'greeter.qml')];
  if (cage) {
    Object.assign(env, {
      QT_QPA_PLATFORM: 'wayland', WLR_BACKENDS: 'x11', WLR_RENDERER: 'pixman',
      WLR_X11_OUTPUTS: '2', XKB_DEFAULT_LAYOUT: 'us', XKB_DEFAULT_VARIANT: 'mac',
    });
    command.unshift('cage', '-s', '-m', 'extend', '--');
  }
  if (layouts) Object.assign(env, {
    XKB_DEFAULT_LAYOUT: 'us,us', XKB_DEFAULT_VARIANT: 'mac,', XKB_DEFAULT_OPTIONS: 'grp:win_space_toggle',
  });
  child = spawn(command.shift(), command, { env, stdio: 'inherit' });
  child.on('exit', (code, signal) => {
    assert.equal(code, 0, `Unexpected exit: ${signal || code}`);
    assert.equal(step, 3);
    for (const file of ['sharp.png', 'blur.jpg'])
      assert.ok(fs.statSync(path.join(lab, 'qs-greeter', file)).size > 0);
    if (layouts) {
      // Nested X11 may restore its own group on release. This checks that
      // the greeter reports the compositor's change to the second group.
      assert.equal(fs.readFileSync(path.join(lab, 'switched'), 'utf8'), 'US');
    }
    assert.equal(fs.readFileSync(history, 'utf8'), 'hyprland');
    if (automatic) assert.equal(fs.readFileSync(account, 'utf8'), 'demo');
    else assert.ok(!fs.existsSync(account));
    console.log('Greeter cancellation, rejection, retry and Hyprland launch request passed');
  });
  setTimeout(() => {
    if (cage) {
      const windows = execFileSync('xdotool', ['search', '--onlyvisible', '--name', '.*'], { env, encoding: 'utf8' });
      const outputs = windows.trim().split('\n').slice(-2);
      assert.equal(outputs.length, 2);
      const target = outputs.at(-1);
      execFileSync('xdotool', ['windowfocus', '--sync', target], { env, timeout: 1000 });
      if (layouts) keys('Super_L+space');
      if (process.env.CAPTURE_DIR) outputs.forEach((id, index) => {
        execFileSync('xdotool', ['windowraise', id, 'windowsize', id, '1024', '768', 'sleep', '0.5'], { env });
        execFileSync('magick', ['import', '-window', id,
          path.join(process.env.CAPTURE_DIR, `greeter-wayland-${index}.png`)], { env });
      });
    }
    if (!automatic) setTimeout(() => keys('d', 'e', 'm', 'o', 'Return'), audio ? 1300 : 0);
  }, 1800);
  setTimeout(() => process.exit(1), 10000).unref();
});
