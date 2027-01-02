// Isolate the window manager and native services, retaining real panel QML.
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync } = require('node:child_process');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname, '../..');
const [output, baseline] = process.argv.slice(2).map(arg => path.resolve(arg));
if (!output) throw new Error('Usage: node panels.cjs NEW_DIRECTORY [BASELINE_DIRECTORY]');
fs.mkdirSync(output);
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'panel-render-'));

function mock(name, types) {
  const dir = path.join(work, ...name.split('.'));
  fs.mkdirSync(dir, { recursive: true });
  const definitions = [`module ${name}`];
  for (const [key, body] of Object.entries(types)) {
    const type = key.split(' ').at(-1);
    definitions.push(`${key} 1.0 ${type}.qml`);
    fs.writeFileSync(path.join(dir, `${type}.qml`),
      (key.startsWith('singleton ') ? 'pragma Singleton\n' : '') + `import QtQuick\n${body}\n`);
  }
  fs.writeFileSync(path.join(dir, 'qmldir'), definitions.join('\n') + '\n');
}

try {
  for (const name of fs.readdirSync(root).filter(file => /\.(qml|js)$/.test(file)))
    fs.copyFileSync(path.join(root, name), path.join(work, name));
  const visual = path.join(work, 'tests/visual');
  fs.mkdirSync(visual, { recursive: true });
  fs.symlinkSync(path.join(root, '../lucide/svg'), path.join(visual, 'icons'));
  fs.copyFileSync(path.join(__dirname, 'Panels.qml'), path.join(visual, 'Panels.qml'));
  fs.copyFileSync(path.join(__dirname, 'PanelFixture.qml'), path.join(work, 'PinnableCenter.qml'));
  // Keep NetworkSettings and its real profile buttons, replace the process boundary.
  fs.writeFileSync(path.join(work, 'DesktopPage.qml'), `import QtQuick.Layouts
ColumnLayout {
  required property var settingsWindow
  readonly property var controller: settingsWindow.controller
  property string helper
  property int timeoutSeconds
  property bool busy: false
  property bool headerRefresh: false
  property string error: ""
  readonly property var snapshot: controller.snapshot
  function run(action, args) { controller.run(action, args) }
}`);
  mock('Quickshell', {
    Scope: 'QtObject { default property list<QtObject> children }',
    QsMenuAnchor: `Item {
      property var menu
      component Anchor: QtObject { property var item }
      property Anchor anchor: Anchor {}
      visible: false
      signal closed()
      function open() { visible = true }
      function close() { visible = false; closed() }
    }`,
    'singleton DesktopEntries': 'QtObject { function heuristicLookup(name) { return null } }',
    'singleton Quickshell': 'QtObject { property string clipboardText; function iconPath(name, check) { return "" } }',
  });
  // Render the Control Center content without opening a window or attaching to the tray.
  for (const [name, source] of Object.entries({
    MorphPreview: 'QtObject { property var window; property var surface; property bool visible }',
    BarMorph: `Item {
      required property var host
      property var previewWindow
      property var sourceItem
      property int bodyTop: 52
      property real bodyRadius
      property real bodyLeft
      property rect capsule: Qt.rect(0, 0, 32, 32)
      readonly property Item contentItem: host.panel.contentItem
      function animate(open) {}
      function reset() {}
    }`,
  })) fs.writeFileSync(path.join(work, name + '.qml'), 'import QtQuick\n' + source);
  mock('Quickshell.Services.SystemTray', {
    'singleton SystemTray': 'QtObject { property var items: ({ values: [] }) }',
    Status: 'QtObject { enum State { Active, Passive, NeedsAttention } }',
    TrayFixture: 'import Quickshell.Services.SystemTray\nQtObject { function setItems(values) { SystemTray.items = { values } } }',
  });
  // The synthetic item list is a JS array, not a native ObjectModel.
  const tray = path.join(work, 'TrayModule.qml');
  fs.writeFileSync(tray, fs.readFileSync(tray, 'utf8').replace('model: tray.items', 'model: tray.items.values'));
  mock('Quickshell.Networking', { ConnectionState: 'QtObject { enum State { Connecting } }' });
  mock('Quickshell.Services.Mpris', {
    'singleton Mpris': 'QtObject { property var players: ({ values: [] }) }',
    PlayerFixture: 'import Quickshell.Services.Mpris\nQtObject { function setPlayers(values) { Mpris.players = { values } } }',
  });
  mock('Quickshell.Services.Pipewire', {
    PwNodePeakMonitor: 'QtObject { property var node; property bool enabled; property real peak: 0.38 }',
  });
  const runner = process.env.QMLTESTRUNNER || '/usr/lib/qt6/bin/qmltestrunner';
  const env = { ...process.env, HOME: work, QT_QPA_PLATFORM: 'offscreen', QT_QUICK_BACKEND: 'software',
    QT_SCALE_FACTOR: '1', LC_ALL: 'C' };
  for (const [file, imports] of [[path.join(visual, 'Panels.qml'), ['-import', work]], [path.join(__dirname, 'BluetoothVisual.qml'), []]])
    execFileSync(runner, [...imports, '-input', file], { cwd: output, stdio: 'inherit', env });
  const images = fs.readdirSync(output).filter(name => name.endsWith('.png'));
  assert.equal(images.length, 36 + 8 * 2 * 2 * 3 + 6 + 8 + 12 + 4 + 12 + 4 + 8 + 4 + 16 + 12);
  if (baseline) {
    const changed = images.filter(name => !fs.existsSync(path.join(baseline, name))
      || !fs.readFileSync(path.join(output, name)).equals(fs.readFileSync(path.join(baseline, name))));
    assert.deepEqual(changed, [], 'Changed panel captures');
  }
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
