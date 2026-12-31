// Run explicitly: this test observes real Qt timer callbacks for just over a minute.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { test } = require('node:test');

test('Daylight idle callback budget', { timeout: 80000 }, t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'daylight-idle-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const source = fs.readFileSync(path.join(__dirname, '../WallpaperLibrary.qml'), 'utf8');
  // Expose the production timer without replacing its handler or clock.
  fs.writeFileSync(path.join(dir, 'WallpaperLibrary.qml'),
    source.replace('id: library', 'id: library\n  property alias probeTimer: rotation'));
  fs.writeFileSync(path.join(dir, 'shell.qml'), `
    import QtQuick
    import Quickshell
    ShellRoot {
      component Probe: WallpaperLibrary {
        folder: ""
        browsing: false
        applying: true
        state: ({mode: "daylight"})
        property int ticks: 0
        Component.onCompleted: probeTimer.triggered.connect(() => ticks++)
      }
      Probe { id: ac }
      Probe { id: battery; onBattery: true }
      Probe {
        id: output
        onBattery: true
        outputs: ["TEST"]
        state: ({mode: "daylight", intervals: {TEST: 5}})
      }
      Probe { id: paused; state: ({mode: "daylight", pausedUntil: -1}) }
      Probe { id: unplugged; onBattery: true; state: ({mode: "daylight", pauseBattery: true}) }
      Timer {
        running: true
        interval: 63500
        onTriggered: {
          console.log("DAYLIGHT_COUNTS", JSON.stringify(
            [ac, battery, output, paused, unplugged].map(p => p.ticks)))
          Qt.quit()
        }
      }
    }
  `);
  const result = spawnSync('qs', ['-p', dir], {
    env: { ...process.env, QT_QPA_PLATFORM: 'offscreen', XDG_CACHE_HOME: dir, XDG_RUNTIME_DIR: dir },
    encoding: 'utf8', timeout: 75000
  });
  const log = result.stdout + result.stderr;
  assert.equal(result.status, 0, result.error?.message || log);
  const counts = log.match(/DAYLIGHT_COUNTS\s+(\[[0-9,]+\])/);
  assert.ok(counts, log);
  assert.deepEqual(JSON.parse(counts[1]), [4, 1, 4, 0, 0], log);
});
