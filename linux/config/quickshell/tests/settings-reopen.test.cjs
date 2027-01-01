const { test } = require('node:test');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');

// Opt in on i3: this briefly maps a real FloatingWindow and takes focus.
test('Settings reopens after the window manager closes its native window', {
  skip: process.env.QS_TEST_I3 !== '1'
}, t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'qs-settings-'));
  let started = false;
  t.after(() => {
    try { if (started) qs('kill'); }
    finally { fs.rmSync(dir, { recursive: true, force: true }); }
  });
  const title = path.basename(dir);
  const source = fs.readFileSync(path.join(__dirname, '../SystemSettings.qml'), 'utf8');
  const open = source.match(/^  function open\(targetScreen\) \{[\s\S]*?^  \}/m)[0];
  fs.writeFileSync(path.join(dir, 'shell.qml'), `
import Quickshell
import Quickshell.Io
import QtQuick
FloatingWindow {
  id: window
  title: "${title}"
  visible: false
  implicitWidth: 300
  implicitHeight: 200
  property string section: "system"
  property var navigation: []
  property int position: 0
  Timer { id: searchReveal; property bool waiting: false }
  Timer { id: restorePage }
  TextInput { id: settingsSearch }
  Item { id: content }
  ${open}
  IpcHandler {
    target: "probe"
    function launch(): void { window.open(null) }
  }
}`);
  const run = (cmd, ...args) => execFileSync(cmd, args, { timeout: 3000, encoding: 'utf8' });
  const qs = (...args) => run('qs', '-p', dir, ...args);
  qs('-d');
  started = true;
  const mapped = () => run('i3-msg', '-t', 'get_tree').includes(`"${title}"`);
  function expectMapped(expected) {
    const deadline = Date.now() + 750;
    while (mapped() !== expected) {
      assert.ok(Date.now() < deadline, expected ? 'window did not appear' : 'window did not close');
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 25);
    }
  }
  const show = () => {
    qs('ipc', 'call', 'probe', 'launch');
    expectMapped(true);
  };
  show();
  for (let i = 0; i < 3; i++) {
    run('i3-msg', `[title="^${title}$"] kill`);
    expectMapped(false);
    show();
  }
});
