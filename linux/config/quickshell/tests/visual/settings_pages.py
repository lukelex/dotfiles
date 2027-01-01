"""Capture the real settings pages against isolated Qt models and inert processes."""
import argparse
import filecmp
import json
import os
import resource
import time
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def module(base, name, declarations):
  directory = base.joinpath(*name.split('.'))
  directory.mkdir(parents=True, exist_ok=True)
  lines = ['module ' + name]
  for declaration, body in declarations.items():
    kind = declaration.split()[-1]
    lines.append(f'{declaration} 1.0 {kind}.qml')
    preamble = 'pragma Singleton\n' if declaration.startswith('singleton') else ''
    (directory / f'{kind}.qml').write_text(preamble + 'import QtQuick\n' + body)
  (directory / 'qmldir').write_text('\n'.join(lines) + '\n')


def prepare(base):
  # Take the schema, never a developer's preferences or device identifiers.
  fields = json.loads((ROOT.parent / 'system-settings/schema.json').read_text())['fields']
  (base / 'Schema.js').write_text('var fields = ' + json.dumps(fields))
  for pattern in ('*.qml', '*.js'):
    for directory in ('', 'lock', 'greeter'):
      (base / directory).mkdir(exist_ok=True)
      for source in (ROOT / directory).glob(pattern):
        shutil.copyfile(source, base / directory / source.name)
  shutil.copyfile(HERE / 'SettingsPages.qml', base / 'SettingsPages.qml')
  (base / 'icons').symlink_to(ROOT.parent / 'lucide/svg')
  # Flat synthetic image; don't load any wallpaper from the user's home.
  (base / 'Pictures').mkdir()
  (base / 'Pictures' / 'sample.png').symlink_to(base / 'wallpaper.png')
  subprocess.run(['magick', '-size', '320x180', 'xc:#395572', str(base / 'wallpaper.png')], check=True)
  module(base, 'Quickshell', {
    'FloatingWindow': '''Rectangle {
      property string title
      property bool minimized
      property size minimumSize
      property var screen: ({ width: 1280, height: 960 })
    }''',
    'Scope': 'Item {}',
    'singleton DesktopEntries': 'QtObject { property var applications: ({ values: [] }) }',
    'ObjectModel': 'QtObject { property var values: [] }',
    'singleton Quickshell': '''QtObject {
      property string session: "x11"
      property string clipboardText
      property var screens: []
      function shellPath(name) { return ''' + json.dumps(str(ROOT) + '/') + ''' + name }
      function env(name) { return name === "HOME" ? ''' + json.dumps(str(base)) + '''
        : name === "XDG_SESSION_TYPE" ? session : "" }
    }'''
  })
  module(base, 'Quickshell.Io', {
    'FileView': '''QtObject {
      property string path
      property bool printErrors
      property bool watchChanges
      signal fileChanged()
      function text() { return "" }
      function reload() {}
    }''',
    'Process': '''QtObject {
      id: process
      property bool running: false
      property bool stdinEnabled: false
      property var command: []
      property var stdout
      property var stderr
      signal exited(int code, int status)
      signal started()
      property string input
      property int catalogueAttempts: 0
      property bool failOne: true
      onRunningChanged: if (running && command[4]?.endsWith("/qs-wallpaper")) {
        Qt.callLater(function reportWallpaper() {
          if (!process) return
          const image = Qt.resolvedUrl("../../wallpaper.png").toString()
          if (command[5] === "scenes" && ++catalogueAttempts === 1) {
            running = false
            exited(1, 0)
            return
          }
          if (command[5] === "scenes") stdout.text = JSON.stringify({version: 1,
            categories: [{id: "lake", name: "Lakes"}, {id: "coast", name: "Coasts"}],
            scenes: [{id: "alpine-lake", name: "Alpine Lake", location: "", categories: ["lake"], featured: true},
              {id: catalogueAttempts === 2 ? "alpine-lake" : "anse", name: "Anse", location: "Seychelles",
                categories: ["coast", catalogueAttempts === 3 ? "unknown" : "lake"], featured: true}]})
          else if (command[5] === "thumbnails") {
            const partial = failOne && command.includes("anse")
            failOne = false
            stdout.text = JSON.stringify({version: 1,
              thumbnails: ["anse", "alpine-lake"].filter(id => command.includes(id) && !(partial && id === "anse"))
                .map(id => ({id, path: image.slice(7)})), errors: partial ? [{id: "anse"}] : []})
            if (partial) { running = false; exited(4, 0); return }
          }
          else if (["daylight", "daylightInspect"].includes(command[5])) stdout.text = image
          else stdout.read(JSON.stringify({ enabled: true, limit: 1024, minutes: 0, favorites: [],
            daylightScenes: ["", "scene:anse"],
            mode: command[5] === "applyDaylight" ? "daylight" : "shuffle",
            rules: command[5] === "applyDaylight" ? { daylight: command[7] } : {},
            previews: { "": image }, sources: { "": image }, recent: [image],
            layout: { position: "fill", outputs: {} } }))
          running = false
          exited(0, 0)
        })
      } else if (running && command[2]?.endsWith("/qs-wallpaper")) {
        Qt.callLater(() => {
          const image = Qt.resolvedUrl("../../Pictures/sample.png").toString()
          if (command[3] === "browse") stdout.text = JSON.stringify({rows: [{url: image, modified: 100}]})
          else stdout.read(JSON.stringify({source: image, url: image, size: "320 × 180"}))
          running = false
          exited(0, 0)
        })
      } else if (running && command[5] === "fingerprints") {
        Qt.callLater(() => {
          running = false
          exited(1, 0)
        })
      } else if (running && command[4] === "users") {
        started()
        Qt.callLater(() => {
          stdout.text = JSON.stringify({manage: true, password: true, sudo: true, users: [
            {name: "alex", fullName: "Alex Smith", current: true, supported: true, uid: 1000, home: "/home/alex", wheel: true},
            {name: "jordan", fullName: "Jordan Lee", current: false, supported: true, uid: 1001, home: "/home/jordan", wheel: false}
          ]})
          running = false
          exited(0, 0)
        })
      } else if (running && command[3]?.endsWith("/qs-desktop")) {
        started()
        Qt.callLater(finish)
      }
      function finish() {
        const samples = {
          "network_settings": { editor: true, profiles: [{ name: "Ethernet", uuid: "wired", active: true,
            dns: ["192.0.2.1"], families: [{ version: 4, servers: "", ignore: false }] },
            { name: "Office", uuid: "work", vpn: true, active: false, activation: "", pending: false }],
            proxy: { mode: "manual", writable: true, endpoints: [{ protocol: "http", host: "proxy.example", port: 8080 }] } },
          "updates": { installed: ["linux 6.12", "pacman 7.0"], canCheck: true, canUpgrade: true,
            updates: { time: "2026-01-15 12:30", packages: ["linux 6.12 -> 6.13"] }, scheduled: false, canAur: true, terminal: true },
          "user_environment": { variables: [{ name: "EDITOR", value: "nano" }] },
          "date_time": { zone: "Europe/Copenhagen", zones: ["UTC", "Europe/Copenhagen", "Asia/Tokyo", "America/Sao_Paulo"],
            zoneDetails: {
              "UTC": {offsets: [[1767225600, 0]]},
              "Europe/Copenhagen": {country: "Denmark", offsets: [[1767225600, 3600]]},
              "Asia/Tokyo": {country: "Japan", offsets: [[1767225600, 32400]]},
              "America/Sao_Paulo": {country: "Brazil", offsets: [[1767225600, -10800]]}
            }, locale: "C", locales: ["C"], canNtp: true, ntp: true, synced: true },
          "appearance": { mode: "dark", choices: [{ key: "cursor-size", label: "Cursor size", current: 24, options: [24, 32], writable: true }] },
          "startup_apps": { apps: [{ key: "app", label: "Calendar", available: true, enabled: true }], services: [] },
          "default_apps": { roles: [{ title: "Browser", detail: "text/html", current: "browser",
            options: [{ name: "Example Browser", id: "browser" }] }] }
        }
        stdout.text = JSON.stringify(samples[command[4]] || {})
        running = false
        exited(0, 0)
      }
      function write(text) { input = text }
    }''',
    'StdioCollector': 'QtObject { property string text: ""; signal streamFinished() }',
    'SplitParser': 'QtObject { signal read(string line) }'
  })
  module(base, 'Quickshell.Services.Pipewire', {
    'singleton Pipewire': 'QtObject { property bool ready: true; property var linkGroups: ({ values: [] }) }',
    'PwObjectTracker': 'QtObject { property var objects: [] }',
    'PwNodePeakMonitor': '''QtObject {
    property bool enabled
    property var node
    readonly property real peak: node ? node.peak : 0
  }'''})
  module(base, 'Quickshell.Bluetooth', {'singleton Bluetooth': '''import Quickshell as QS
    QtObject {
      property QS.ObjectModel adapters: QS.ObjectModel {}
      property QS.ObjectModel devices: QS.ObjectModel {}
    }'''})
  module(base, 'Quickshell.Networking', {'singleton WifiSecurityType': '''QtObject {
    enum Security { Open, Owe, Unknown }
    function toString(value) { return "Secured" }
  }'''})


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('output', type=Path)
  parser.add_argument('--compare', type=Path)
  parser.add_argument('--profile', action='store_true', help='Report offscreen rendering time and peak RSS')
  args = parser.parse_args()
  args.output.mkdir(parents=True, exist_ok=False)
  with tempfile.TemporaryDirectory() as work:
    base = Path(work)
    prepare(base)
    runner = os.environ.get('QMLTESTRUNNER', '/usr/lib/qt6/bin/qmltestrunner')
    start = time.monotonic()
    subprocess.run([runner, '-import', work, '-input', str(base / 'SettingsPages.qml')],
      cwd=args.output, check=True, env={**os.environ, 'HOME': work, 'QT_QPA_PLATFORM': 'offscreen',
        'QT_QUICK_BACKEND': 'software', 'QT_SCALE_FACTOR': '1', 'LC_ALL': 'C'})
    if args.profile:
      usage = resource.getrusage(resource.RUSAGE_CHILDREN)
      print(f'Fixture run: {time.monotonic() - start:.2f}s wall, '
        f'{usage.ru_utime + usage.ru_stime:.2f}s child CPU, {usage.ru_maxrss / 1024:.1f} MiB peak child RSS')
  images = sorted(args.output.glob('*.png'))
  extra_pages = (ROOT / 'SettingsRegistry.js').read_text().count('page: "')
  # Both session types now include the lock screen page.
  expected = (17 + 17 + 4 + 2 * extra_pages) * 4
  if len(images) != expected:
    raise SystemExit(f'Expected {expected} captures, got {len(images)}')
  if args.compare:
    changed = [p.name for p in images if not (args.compare / p.name).is_file()
      or not filecmp.cmp(p, args.compare / p.name, shallow=False)]
    if changed:
      raise SystemExit('Missing or changed pages:\n' + '\n'.join(changed))


if __name__ == '__main__':
  main()
