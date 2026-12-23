"""Compare rendered i3 bars without touching the current desktop or its devices."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

config = Path(__file__).resolve().parents[3]
destination = Path('/home/test/dotfiles/linux/config')
qs = destination / 'quickshell'
seconds = int(sys.argv[1]) if len(sys.argv) > 1 else 600
screens = int(sys.argv[2]) if len(sys.argv) > 2 else 1
assert screens in (1, 2) and seconds >= 4

# Inject just the measurement boundaries into a private copy of the real entrypoint.
probe = '''
  property int expectedScreens: Number(Quickshell.env("QS_SCREENS"))
  function healthy() {
    const preferences = bar.preferences
    const rust = Quickshell.env("QS_BACKEND") === "rust"
    const panels = Object.values(bar.panelsByScreen)
    return preferences.ready && webcamLoader.item?.directMonitorReady
      && preferences.backend.ready === rust && webcamLoader.item.directAccess.running !== rust
      && preferences.watchingInput === rust && preferences.inputEvents.running !== rust
      && Quickshell.screens.length === expectedScreens && panels.length === expectedScreens
      && panels.every(p => p.visible && p.width > 0 && p.height > 0)
  }
  Timer {
    interval: 4000
    running: true
    onTriggered: {
      if (!healthy()) {
        console.error("Desktop not ready", bar.preferences.ready, webcamLoader.item?.directMonitorReady,
          bar.preferences.watchingInput, Quickshell.screens.length, Object.keys(bar.panelsByScreen))
        Qt.quit()
        return
      }
      console.log("MEASURING")
      finish.start()
    }
  }
  Timer {
    id: finish
    interval: Number(Quickshell.env("QS_FIXTURE_SECONDS")) * 1000
    onTriggered: {
      if (healthy()) console.log("MEASURED")
      Qt.quit()
    }
  }
}
'''

with tempfile.TemporaryDirectory() as tmp:
  # Quickshell watches the whole configuration. A checkout edit halfway
  # through an alternating run would silently replace the measured process.
  frozen = Path(tmp)/'quickshell'
  shutil.copytree(config/'quickshell', frozen, ignore=shutil.ignore_patterns('target', '__pycache__'))
  binaries = Path('backend/target/release')
  (frozen/binaries).mkdir(parents=True)
  for name in ('qs-backend', 'qs-audio', 'qs-desktop', 'qs-clipboard'):
    shutil.copy(config/'quickshell'/binaries/name, frozen/binaries)
  # An optional pre-change binary runs with exactly the same QML, settings,
  # display and service fixtures as the current build.
  if len(sys.argv) > 3:
    old = frozen/binaries/'baseline'
    old.mkdir()
    shutil.copy(sys.argv[3], old/'qs-backend')
    service = frozen/'BackendService.qml'
    source = service.read_text()
    path = '"backend/target/release/qs-backend"'
    assert source.count(path) == 1
    service.write_text(source.replace(path, 'Quickshell.env("QS_BASELINE") === "1" ? '
                                     '"backend/target/release/baseline/qs-backend" : ' + path))
  shell = Path(tmp) / 'shell.qml'
  shell.write_text((config / 'quickshell/shell.qml').read_text().rsplit('}', 1)[0] + probe)
  cmd = ['bwrap', '--die-with-parent', '--unshare-all', '--clearenv',
         '--ro-bind', '/usr', '/usr', '--ro-bind', '/etc', '/etc',
         '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib', '/lib64',
         '--symlink', 'usr/bin', '/bin', '--proc', '/proc', '--dev', '/dev',
         '--tmpfs', '/tmp', '--tmpfs', '/run', '--dir', '/home/test',
         '--ro-bind', shutil.which('Xvfb') or '/usr/bin/Xvfb', '/Xvfb']
  for name in ('quickshell', 'system-settings', 'lucide', 'hypr'):
    cmd.extend(['--ro-bind', frozen if name == 'quickshell' else config / name, destination / name])
  cmd.extend(['--ro-bind', shell, qs / 'shell.qml', '--chdir', qs / 'backend'])
  cmd.extend(['--ro-bind',config.parent/'scripts/lock-quote',destination.parent/'scripts/lock-quote'])
  for key, value in dict(HOME='/home/test', PATH='/usr/bin', DISPLAY=':99',
                         XDG_RUNTIME_DIR='/run/test', XDG_SESSION_TYPE='x11',
                         QT_QPA_PLATFORM='xcb', QT_QUICK_BACKEND='software',
                         QS_ISOLATED_DESKTOP='1', QS_SCREENS=str(screens),
                         QS_COMPARE_BASELINE=str(int(len(sys.argv) > 3)),
                         PYTHONPATH=str(qs / 'backend')).items():
    cmd.extend(['--setenv', key, value])
  cmd.extend(['dbus-run-session', '--', 'bash', '-eu', '-c', '''
    mkdir -m700 "$XDG_RUNTIME_DIR"
    mkdir -m1777 /tmp/.X11-unix
    export DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS"
    extra=()
    if [[ "$QS_SCREENS" == 2 ]]; then extra=(-screen 1 1024x768x24); fi
    /Xvfb :99 -nolisten tcp -screen 0 1280x800x24 "${extra[@]}" &
    for _ in {1..100}; do xdpyinfo >/dev/null 2>&1 && break; sleep .05; done
    echo 'font pango:monospace 9' > /tmp/i3.conf
    i3 -c /tmp/i3.conf &
    for _ in {1..100}; do i3-msg -t get_version >/dev/null 2>&1 && break; sleep .05; done
    export I3SOCK="$(i3 --get-socketpath)"
    pipewire &
    exec python3 -B tests/connectors.py target/release/qs-backend desktop "$1"
  ''', 'desktop', str(seconds)])
  subprocess.run(cmd, check=True)
