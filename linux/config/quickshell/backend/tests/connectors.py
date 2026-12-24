"""Run the actual services in an isolated windowless Quickshell config."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from statistics import median
from types import SimpleNamespace

from benchmark import ROOT, bluez, compare, report


def tree(pid, threads):
  proc = Path('/proc') / str(pid)
  fields = (proc / 'stat').read_text().rsplit(')', 1)[1].split()
  ticks = sum(map(int, fields[11:15]))  # user, system and reaped children
  pss, private = report(pid)[2:]
  for path in proc.glob('task/*/children'):
    task = path.parent
    status = (task / 'status').read_text()
    voluntary = int(status.split('\nvoluntary_ctxt_switches:')[1].split()[0])
    threads[int(task.name)] = (int((task / 'schedstat').read_text().split()[0]), voluntary)
    for child in path.read_text().split():
      cpu, shared, own = tree(child, threads)
      ticks += cpu
      pss += shared
      private += own
  return ticks, pss, private


def verify_monitors(pid, implementation):
  children = Path(f'/proc/{pid}/task/{pid}/children').read_text().split()
  commands = []
  for child in children:
    try:
      commands.append(Path(f'/proc/{child}/cmdline').read_bytes().split(b'\0'))
    except (FileNotFoundError, ProcessLookupError):
      continue
  for name in (b'qs-backend', b'webcam-status.py', b'x11_input.py', b'bluetooth-agent.py'):
    count = sum(any(arg.rsplit(b'/', 1)[-1] == name for arg in args) for args in commands)
    expected = (name == b'qs-backend' if implementation == 'rust'
                else name in (b'webcam-status.py', b'x11_input.py'))
    assert count == int(expected), (name, count, implementation)


def measure(command, env, seconds):
  env['QS_FIXTURE_SECONDS'] = str(seconds)
  with tempfile.TemporaryFile(mode='w+') as log, subprocess.Popen(
      command, env=env, stdout=log, stderr=subprocess.STDOUT) as child:
    try:
      samples = []
      start = time.monotonic()
      while child.poll() is None and time.monotonic() - start < seconds + 20:
        if b'MEASURING' in os.pread(log.fileno(), 65536, 0):
          if not samples and env.get('QS_ISOLATED_DESKTOP') == '1':
            verify_monitors(child.pid, env['QS_BACKEND'])
          try:
            threads = {}
            samples.append((time.monotonic(), *tree(child.pid, threads), threads))
          except (ProcessLookupError, FileNotFoundError, KeyError):
            pass  # A short-lived child exited during the sample.
        try:
          child.wait(timeout=0.7)
        except subprocess.TimeoutExpired:
          continue
      log.seek(0)
      output = log.read()
      assert child.returncode == 0 and 'MEASURED' in output and len(samples) >= 2, output[-3000:]
      assert not any(error in output for error in ('TypeError:', 'ReferenceError:', 'ERROR qml:')), output[-3000:]
      elapsed = samples[-1][0] - samples[0][0]
      cpu = (samples[-1][1] - samples[0][1]) / os.sysconf('SC_CLK_TCK')
      # High resolution for surviving threads; keep the tree tick count too,
      # since it includes CPU spent in short-lived and reaped children.
      def delta(index):
        return sum(b[4][tid][index] - a[4][tid][index]
                   for a,b in zip(samples, samples[1:]) for tid in a[4].keys() & b[4].keys())
      return dict(cpu_pct=100*cpu/elapsed, thread_cpu_pct=delta(0)/1e7/elapsed,
                  voluntary_switches_s=delta(1)/elapsed, threads=median(len(s[4]) for s in samples),
                  pss_kib=median(s[2] for s in samples),
                  private_kib=median(s[3] for s in samples))
    finally:
      if child.poll() is None:
        child.kill()


def check(tmp, implementation, session, address):
  home = Path(tmp)
  config = home / 'dotfiles/linux/config'
  qs = config / 'quickshell'
  settings = config / 'system-settings'
  settings.mkdir(parents=True)
  (qs / 'scripts').mkdir(parents=True)
  (qs / 'backend/target/release').mkdir(parents=True)
  release = qs/'backend/target/release'
  (release/'qs-audio').symlink_to(Path(sys.argv[1]).resolve().with_name('qs-audio'))
  # Legacy CLI writes are suppressed too. Resident input operations require
  # a private X server (see the session selection below).
  (release/'qs-backend').write_text('''#!/bin/sh
case "$1 $2" in "settings apply"|"settings apply-x11-input") exit 0;; esac
exec "$QS_TEST_BINARY" "$@"
''')
  (release/'qs-backend').chmod(0o755)
  for name in ['SystemPreferences', 'BackendService', 'BackendChannel', 'BackendAction', 'BackendProbe', 'BluetoothManager',
               'UsbStorageService', 'WebcamService', 'OpenEffectsService', 'HeadsetService', 'VpnService',
               'MonitorService', 'AudioMixer']:
    shutil.copy(ROOT.parent / (name + '.qml'), qs)
  shutil.copy(ROOT / 'tests/connectors.qml', qs / 'shell.qml')
  shutil.copy(ROOT.parent / 'bluetooth-agent.py', qs)
  shutil.copy(ROOT.parent / 'audio-mixer.py', qs)
  shutil.copy(ROOT.parent.parent/'system-settings/monitors.py',settings)
  (settings/'monitor-profiles.json').write_text('{"version":1,"automatic":true,"profiles":[]}')
  shutil.copy(ROOT.parent / 'scripts/webcam-status.py', qs / 'scripts')
  shutil.copy(ROOT.parent.parent / 'system-settings/usb-storage.py', settings)
  shutil.copy(ROOT.parent.parent / 'system-settings/preferences.json', settings)
  # Stub preferences application so no live keyboard/mouse settings can be changed.
  shutil.copy(ROOT.parent.parent/'system-settings/settings.py',settings/'schema.py')
  shutil.copy(ROOT.parent.parent/'system-settings/schema.json',settings)
  (settings/'settings.py').write_text('''from schema import atomic_write, load
import os, sys
if __name__ == '__main__' and sys.argv[1] in ('describe','describe-input'):
  os.execv(sys.executable,[sys.executable,'-S',os.path.join(os.path.dirname(__file__),'schema.py'),sys.argv[1]])
''')
  shutil.copy(ROOT.parent.parent / 'system-settings/x11_input.py', settings)
  disks = {'blockdevices': [{'type':'disk','tran':'usb','path':'/dev/example','disk-seq':22,
                            'children':[{'type':'part','path':'/dev/example1'}]}]}
  for name, script in [('lsblk', "echo '" + json.dumps(disks) + "'"), ('findmnt','exit 1'),
                       ('udisksctl', 'echo "$@" >> "$HOME/actions"; echo "fixture mounted"'),
                       ('pactl', '''if [ "$1" = subscribe ]; then exec sleep 45; fi
echo '{"sinks":[],"sources":[],"sink_inputs":[],"source_outputs":[],"cards":[]}' '''),
                       ('systemctl','exit 1'),('xset','exit 0'),
                       ('autorandr','exit 0'),('xrandr','exit 0'),('hyprctl','echo "[]"'),
                       ('headsetcontrol', '''echo '{"devices":[]}' '''),
                       ('openeffectsctl','exit 1'), ('nordvpn', 'echo "Status: Disconnected"')]:
    path = home / name
    path.write_text('#!/bin/sh\n' + script + '\n')
    path.chmod(0o755)
  env = dict(os.environ, HOME=tmp, XDG_CONFIG_HOME=tmp, XDG_SESSION_TYPE=session, QS_FIXTURE_SECONDS='0',
             XDG_RUNTIME_DIR=tmp, HYPRLAND_INSTANCE_SIGNATURE='fixture' if session=='wayland' else '',
             XAUTHORITY=os.environ.get('XAUTHORITY', str(Path.home()/'.Xauthority')),
             DOTFILES_PREFERENCES=str(settings/'preferences.json'), DBUS_SYSTEM_BUS_ADDRESS=address,
             PULSE_SERVER='unix:'+str(home/'absent'), QS_TEST_BINARY=str(Path(sys.argv[1]).resolve()),
             QS_STORAGE_UTIL_LINUX='1', PATH=tmp+':/usr/bin:/bin', QS_BACKEND=implementation, QT_QPA_PLATFORM=platform)
  if platform == 'wayland' and 'WAYLAND_DISPLAY' in env:
    env['WAYLAND_DISPLAY'] = str(Path(os.environ['XDG_RUNTIME_DIR'])/env['WAYLAND_DISPLAY'])
  command = ['quickshell', '--no-color', '--path', qs/'shell.qml']
  if seconds:
    return measure(command, env, seconds)
  process = subprocess.run(command, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=22, text=True)
  assert 'CONNECTORS_OK' in process.stdout and process.returncode == 0, process.stdout
  assert 'ERROR qml:' not in process.stdout and 'TypeError:' not in process.stdout, process.stdout
  assert (home / 'actions').read_text().splitlines() == ['mount --block-device /dev/example1']
  print(implementation, session, platform, 'ok')


def desktop(implementation):
  return measure(['quickshell', '--no-color', '--path', ROOT.parent / 'shell.qml'],
                 dict(os.environ, QS_BACKEND='rust' if implementation == 'baseline' else implementation,
                      QS_BASELINE='1' if implementation == 'baseline' else '0'), seconds)


platform = sys.argv[2] if len(sys.argv) > 2 else 'offscreen'
seconds = int(sys.argv[3]) if len(sys.argv) > 3 else 0
if platform == 'desktop':
  if os.getenv('QS_ISOLATED_DESKTOP') != '1' or seconds < 4:
    sys.exit('Use tests/desktop.py inside its isolated session')
  modes = ['python', 'rust']
  if os.getenv('QS_COMPARE_BASELINE') == '1':
    modes.insert(1, 'baseline')
  compare('desktop', {mode:mode for mode in modes}, SimpleNamespace(runs=3), desktop)
  sys.exit()
private_x = os.getenv('QS_ISOLATED_DESKTOP') == '1' and os.getenv('DISPLAY')
if platform == 'xcb' and not private_x:
  sys.exit('Run xcb inside a private X server with QS_ISOLATED_DESKTOP=1')
sessions = {'wayland': ['wayland'], 'xcb': ['x11'],
            'offscreen': ['x11', 'wayland'] if private_x else ['wayland']}
address = os.environ['DBUS_SESSION_BUS_ADDRESS']
bus, loop = bluez(address)
try:
  for session in sessions[platform]:
    def run(implementation):
      from hypr_socket import compositor, empty_desktop
      with tempfile.TemporaryDirectory() as tmp, compositor(tmp,empty_desktop):
        return check(tmp, implementation, session, address)
    if seconds:
      compare(session, {'python': 'python', 'rust': 'rust'}, SimpleNamespace(runs=3), run)
    else:
      run('python')
      run('rust')
finally:
  loop.quit()
  bus.close_sync(None)
