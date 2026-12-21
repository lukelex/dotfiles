"""Compare the installed shortcut entry points against isolated desktop fixtures."""
import argparse
import ctypes
import os
from pathlib import Path
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time

from gi.repository import Gio, GLib
from benchmark import ROOT, bluez, compare, report
from service_benchmark import cpu
from services import executable


def setup(root):
  config = root/'dotfiles/linux/config'
  config.mkdir(parents=True)
  (config/'quickshell').symlink_to(ROOT.parent)
  (config.parent/'variables.env').write_text(
    'DOTFILES="$HOME/dotfiles"\nLUCIDE_PATH=/icons\nTHEME_STATE_FILE="$HOME/theme"\n')
  (root/'leds/test_kbd').mkdir(parents=True)
  (root/'leds/test_kbd/brightness').write_text('1\n')
  (root/'leds/test_kbd/max_brightness').write_text('2\n')
  (root/'acpi').mkdir()
  (root/'acpi/platform_profile').write_text('balanced\n')
  (root/'acpi/platform_profile_choices').write_text('quiet balanced performance\n')
  for name, path in [('acpi','/sys/firmware/acpi'), ('leds','/sys/class/leds')]:
    subprocess.run(['mount','--bind',root/name,path],check=True)
  (root/'preferences.json').write_bytes((ROOT.parent.parent/'system-settings/preferences.json').read_bytes())
  for name, action in {
    'wpctl':'echo "Volume: 0.50"', 'light':'echo "45.00"', 'upower':'exit 0',
    'ddcutil':'''case "$1" in
      detect) printf 'Display 1\\n I2C bus: /dev/i2c-1\\n';;
      *) echo 'current value = 42, max value = 100';;
    esac''',
    'systemctl':'echo inactive', 'gh':'echo "[]"', 'playerctl':'exit 0',
    'notify-send':'exit 0', 'play':'exit 0', 'satty':'exit 1', 'wl-copy':'exit 0',
    'kvantummanager':'exit 0', 'gsettings':'echo true', 'qs':'exit 0',
    'grim':'echo image > "$3"', 'u_exit':'exit 1', 'bluetoothctl':'exit 1',
    'hyprctl':'''case "$*" in
      *getoption*) echo '{"str":"master"}';;
      *activewindow*) echo '{"workspace":{"id":1},"floating":false}';;
      *clients*) echo '[]';;
      *monitors*) echo '[{"name":"DP-1","focused":true}]';;
    esac''',
  }.items():
    executable(root/name,action)
  addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
  return dict(HOME=str(root), PATH=f'{root}:/usr/bin', XDG_CONFIG_HOME=str(root/'.config'),
              XDG_RUNTIME_DIR=str(root), HYPRLAND_INSTANCE_SIGNATURE='fixture',
              GSETTINGS_BACKEND='memory', I3SOCK=str(root/'i3'),
              CAMERA=str(root/'no-camera'), DBUS_SESSION_BUS_ADDRESS=addr,
              DBUS_SYSTEM_BUS_ADDRESS=addr, DOTFILES_PREFERENCES=str(root/'preferences.json'))


def processes(pid):
  yield pid
  for child in Path(f'/proc/{pid}/task/{pid}/children').read_text().split():
    yield from processes(child)


def sample(pid):
  switches = anon = pss = 0
  for child in processes(pid):
    pss += report(child)[2]
    for line in Path(f'/proc/{child}/status').read_text().splitlines():
      if line.startswith('voluntary_ctxt_switches:'):
        switches += int(line.split()[1])
      if line.startswith('RssAnon:'):
        anon += int(line.split()[1])
  return switches, anon, pss


def reap():
  # We are the subreaper in this private fixture. Include CPU time for
  # orphaned pipeline stages and fire-and-forget commands too.
  try:
    while True:
      os.waitpid(-1,0)
  except ChildProcessError:
    pass


def batch(cmd,env,count):
  start = cpu()
  for _ in range(count):
    subprocess.run(cmd,env=env,capture_output=True,timeout=6,check=True)
    reap()
  return dict(cpu_ms=(cpu()-start)/count)


def resident(cmd, env, seconds, server):
  start = cpu()
  with subprocess.Popen(cmd, env=env, stdout=subprocess.DEVNULL, start_new_session=True) as proc:
    conn = None
    try:
      if cmd[1].name == 'i3-workspaces':
        conn, _ = server.accept()
        conn.settimeout(3)
        magic, n, kind = struct.unpack('=6sII',conn.recv(14, socket.MSG_WAITALL))
        assert magic == b'i3-ipc' and kind == 2
        assert b'workspace' in conn.recv(n, socket.MSG_WAITALL)
        data = b'{"success":true}'
        conn.sendall(struct.pack('=6sII',magic,len(data),kind)+data)
      time.sleep(.35)
      assert proc.poll() is None,cmd
      before = sample(proc.pid)
      time.sleep(seconds)
      assert proc.poll() is None,cmd
      after = sample(proc.pid)
    finally:
      if proc.poll() is None:
        os.killpg(proc.pid,signal.SIGTERM)
        proc.wait(4)
      if conn:
        conn.close()
  reap()
  return dict(cpu_ms=cpu()-start, switches=(after[0]-before[0])/seconds,
              anon_kib=after[1], pss_kib=after[2])


def main(root,args):
  if ctypes.CDLL(None).prctl(36,1,0,0,0) != 0:  # PR_SET_CHILD_SUBREAPER
    raise RuntimeError('subreaper unavailable')
  env = setup(root)
  bus,loop = bluez(env['DBUS_SESSION_BUS_ADDRESS'])
  power = 'org.freedesktop.UPower'
  bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus',
                'RequestName',GLib.Variant('(su)',(power,0)),None,0,3000,None)
  xml=f'<node><interface name="{power}"><method name="EnumerateDevices"><arg type="ao" direction="out"/></method></interface></node>'
  bus.register_object('/org/freedesktop/UPower',Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],
                      lambda *a:a[-1].return_value(GLib.Variant('(ao)',([],))),None,None)
  dropin=root/'.config/systemd/user/quickshell.service.d/60-dotfiles-backend.conf'
  dropin.parent.mkdir(parents=True)
  with socket.socket(socket.AF_UNIX) as server:
    server.bind(env['I3SOCK'])
    server.settimeout(4)
    server.listen()
    for spec in [
      'audio vol inc','audio mic inc','backlight inc quiet','keeb-backlight get',
      'monitors brightness get','performance-profile status','music toggle','theme toggle',
      'hypr-cycle-layout','hypr-focus-mode-toggle','screenshot output','github-review-notify',
      'nightmode get','night-mode-sunset','usb-notify','bluetooth-notify','battery-policy',
      'i3-workspaces','autobright daemon',
    ]:
      name,*rest=spec.split()
      path = ROOT.parents[2]/'scripts'/name
      if name=='nightmode':
        path=ROOT.parent/'scripts/nightmode'
      if name=='night-mode-sunset':
        path=ROOT.parent.parent/'gammastep/night-mode-sunset'
      cmd=['bash',path,*rest]
      def measure(backend):
        dropin.write_text(f'[Service]\nEnvironment=QS_BACKEND={backend}\n')
        if name in ('usb-notify','bluetooth-notify','battery-policy','i3-workspaces','autobright'):
          return resident(cmd,env,args.seconds,server)
        return batch(cmd,env,args.batch)
      compare(spec,{'bash':'python','rust':'rust'},args,measure)
  loop.quit()
  bus.close_sync(None)


if __name__=='__main__':
  parser=argparse.ArgumentParser()
  parser.add_argument('--runs',type=int,default=3)
  parser.add_argument('--seconds',type=int,default=5)
  parser.add_argument('--batch',type=int,default=10)
  if os.environ.get('QS_BENCH_PARENT') is None:
    subprocess.run(['unshare','--user','--map-root-user','--mount','--net','--propagation','private',
                    'dbus-run-session','--',sys.executable,'-B',*sys.argv],check=True,
                   env=dict(os.environ, QS_BENCH_PARENT=os.readlink('/proc/self/ns/mnt')))
  elif os.environ['QS_BENCH_PARENT']==os.readlink('/proc/self/ns/mnt'):
    raise RuntimeError('private mount namespace required')
  else:
    from hypr_socket import compositor
    replies = {
      'j/getoption general:layout':'{"str":"master"}',
      'j/activewindow':'{"workspace":{"id":1},"floating":false}',
      'j/clients':'[]',
      'j/monitors':'[{"name":"DP-1","focused":true}]',
      '/keyword general:layout monocle':'ok',
    }
    with tempfile.TemporaryDirectory() as tmp, compositor(tmp,replies.__getitem__):
      main(Path(tmp),parser.parse_args())
