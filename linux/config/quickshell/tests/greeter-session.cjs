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
assert.ok(process.env.XAUTHORITY && process.env.XAUTHORITY.includes('xvfb-run'),
  'Use a private xvfb-run display');
fs.cpSync(process.argv[2], directory, { recursive: true });
const choices = path.join(directory, 'greeter/Sessions.js');
fs.writeFileSync(choices, fs.readFileSync(choices, 'utf8').replace(/^var available = .*$/m,
  'var available = ["i3","debug","start-hyprland"]'));
const env = {
  HOME: lab, XDG_RUNTIME_DIR: lab, GREETD_SOCK: socket, GREETER_WALLPAPER: 'daylight',
  DISPLAY: process.env.DISPLAY, XAUTHORITY: process.env.XAUTHORITY, PATH: process.env.PATH,
  LD_LIBRARY_PATH: process.env.LD_LIBRARY_PATH || '', QT_QPA_PLATFORM: 'xcb',
  QT_QUICK_BACKEND: 'software', DBUS_SYSTEM_BUS_ADDRESS: 'unix:path=/nonexistent',
};
let child;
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
        reply({ type: 'auth_message', auth_message_type: 'secret', auth_message: 'Password:' });
        setTimeout(() => keys('a', 'b', 'c', step === 0 ? 'Escape' : 'Return'), 250);
      } else if (request.type === 'cancel_session') {
        reply({ type: 'success' });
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
  fs.rmSync(lab, { recursive: true, force: true });
});
server.listen(socket, () => {
  child = spawn('qs', ['-p', path.join(directory, 'greeter.qml')], { env, stdio: 'inherit' });
  child.on('exit', code => {
    assert.equal(code, 0);
    assert.equal(step, 3);
    console.log('Greeter cancellation, rejection, retry and Hyprland launch request passed');
  });
  setTimeout(() => keys('d', 'e', 'm', 'o', 'Return'), 1000);
  setTimeout(() => process.exit(1), 10000).unref();
});
