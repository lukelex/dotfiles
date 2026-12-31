"""Private readiness, inhibitor and dimming tests. No real locker, bus or hardware."""
import argparse
import json
from contextlib import contextmanager
from gi.repository import Gio, GLib
import os
from pathlib import Path
import resource
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from benchmark import ROOT, bluez, compare, report
from services import executable


def until(check):
  end = time.monotonic() + 4
  while not check():
    assert time.monotonic() < end, 'timed out'
    time.sleep(.02)


class Manager:
  state = 'active'
  session = 'test'
  pid = 0

  def __init__(self):
    self.bus, self.loop = bluez(os.environ['DBUS_SESSION_BUS_ADDRESS'])
    self.bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
      'RequestName', GLib.Variant('(su)', ('org.freedesktop.systemd1', 0)), None, 0, 3000, None)
    self.path = '/org/freedesktop/systemd1/unit/dotfiles_2dlock_2eservice'
    for path, iface, data in [
        ('/org/freedesktop/systemd1', 'Manager', '''<property name="Environment" type="as" access="read"/>
          <method name="GetUnit"><arg type="s"/><arg type="o" direction="out"/></method>'''),
        (self.path, 'Service', '<property name="MainPID" type="u" access="read"/>'),
        (self.path, 'Unit', '<property name="ActiveState" type="s" access="read"/>')]:
      xml = f'<node><interface name="org.freedesktop.systemd1.{iface}">{data}</interface></node>'
      self.bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], self.reply, self.get, None)

  def get(self, connection, sender, path, interface, key):
    if key == 'Environment':
      return GLib.Variant('as', ['XDG_SESSION_ID=' + self.session])
    if key == 'ActiveState':
      return GLib.Variant('s', self.state)
    return GLib.Variant('u', self.pid)

  def reply(self, connection, sender, path, interface, method, params, invocation):
    assert params.unpack() == ('dotfiles-lock.service',)
    invocation.return_value(GLib.Variant('(o)', (self.path,)))


@contextmanager
def spawn(cmd, env, **kwargs):
  proc = subprocess.Popen(cmd, env=env, **kwargs)
  try:
    yield proc
  finally:
    if proc.poll() is None:
      proc.terminate()
      proc.wait(timeout=3)


def prepare(root):
  linux = root/'dotfiles/linux'
  scripts = linux/'scripts'
  scripts.mkdir(parents=True)
  settings = linux/'config/system-settings'
  settings.mkdir(parents=True)
  shutil.copy(ROOT.parent.parent/'system-settings/session-lock.py', settings)
  shutil.copy(ROOT.parents[2]/'scripts/lock-with-dim', scripts)
  (settings/'settings.py').write_text('print(5)\n')
  data=json.loads((ROOT.parent.parent/'system-settings/preferences.json').read_text())
  data['display']['lockBrightness']=5
  (settings/'preferences.json').write_text(json.dumps(data))
  executable(scripts/'monitors', 'echo /dev/i2c-7')
  executable(root/'light', '''if [ "$1" = -G ]; then
      if [ -f "$HOME/panel" ]; then cat "$HOME/panel"; else echo 71.0; fi
      exit 0
    fi
    # After supervisor EOF, systemd can send TERM before the restore write.
    if [ "$2" = 71 ] && [ -f "$HOME/interrupt-restore" ]; then
      kill -TERM "$$"
    fi
    echo "panel $2" >> "$HOME/levels"''')
  executable(root/'ddcutil', '''case "$1 $2" in
    "detect ") printf 'Display 1\\n I2C bus: /dev/i2c-7\\n' ;;
    "--bus=7 getvcp") echo "current value = 42, max value = 100" ;;
    "--bus=7 setvcp")
      echo "external $4" >> "$HOME/levels"
      # Losing the worker after dispatch must not replay an applied restore.
      if [ "$4" = 42 ] && [ -f "$HOME/interrupt-restore" ]; then
        rm "$HOME/interrupt-restore"
        kill -KILL "$$"
      fi ;;
    *) exit 1 ;;
  esac''')
  for cmd in ('qs','u_music'):
    executable(root/cmd, 'echo "$@" >> "$HOME/side-effects"')
  executable(root/'systemctl', '''echo "$*" >> "$HOME/calls"
  case "$*" in
    "--user show-environment") echo XDG_SESSION_ID=test ;;
    "--user start dotfiles-lock.service") exit "${FAIL:-0}" ;;
    suspend|hibernate) echo "$*" >> "$HOME/sleep-requests" ;;
    "--user show dotfiles-lock.service -p ActiveState --value") echo active ;;
    *) exit 1 ;;
  esac''')
  locker = '''import os, sys
from pathlib import Path
Path(os.environ['HOME'], 'locker').write_text(str(os.getpid()))
if os.environ.get('FAIL'): sys.exit(1)
if 'XSS_SLEEP_LOCK_FD' in os.environ:
  assert sys.stdin.buffer.read(1) == b'X'
  os.close(int(os.environ['XSS_SLEEP_LOCK_FD']))
sys.stdin.buffer.read(1)
'''
  for cmd in ('blurlock','hyprlock'):
    (scripts/cmd).write_text('#!/usr/bin/python3\n' + locker)
    (scripts/cmd).chmod(0o755)
  addr = os.environ['DBUS_SESSION_BUS_ADDRESS']
  return dict(HOME=str(root), PATH=f'{root}:/usr/bin:/bin', XDG_SESSION_ID='test', XDG_SESSION_TYPE='x11',
    HYPRLAND_INSTANCE_SIGNATURE='fixture', DBUS_SESSION_BUS_ADDRESS=addr, DBUS_SYSTEM_BUS_ADDRESS=addr,
    NOTIFY_SOCKET=str(root/'notify'), PYTHONDONTWRITEBYTECODE='1')


def service(root, cmd, env, notify, panel=None, adjusted=None):
  if panel is not None:
    (root/'panel').write_text(str(panel))
  levels = root/'levels'
  levels.unlink(missing_ok=True)
  (root/'side-effects').unlink(missing_ok=True)
  with spawn(cmd+['serve'], env, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
    until(lambda: (root/'locker').exists())
    assert not select.select([notify], [], [], .12)[0]
    assert not levels.exists() and not (root/'side-effects').exists()
    if env['XDG_SESSION_TYPE']=='x11':
      proc.stdin.write(b'X')
      proc.stdin.flush()
    else:
      (root/'ack').touch()
    assert select.select([notify], [], [], 3)[0] and notify.recv(128)==b'READY=1'
    dimmed = ['panel 5','external 5'] if panel is None else ['external 5']
    until(lambda: levels.exists() and 'external 5' in levels.read_text())
    assert levels.read_text().splitlines()==dimmed
    if panel is not None:
      (root/'panel').write_text(str(adjusted))
    until(lambda: (root/'side-effects').exists() and len((root/'side-effects').read_text().splitlines())==2)
    (root/'interrupt-restore').touch()
    # Closing stdin unlocks. Wait for the dim process to close its inherited
    # stdout too, so a late duplicate write cannot escape the assertion.
    proc.communicate(timeout=3)
    assert proc.returncode==0
    restored = levels.read_text().splitlines()[len(dimmed):]
    expected = ['panel 71'] if panel is None else ([f'panel {panel}'] if adjusted==0 else [])
    assert restored==expected+['external 42'], restored
  (root/'panel').unlink(missing_ok=True)
  (root/'locker').unlink()


def test(root, cmd, env, manager, notify):
  with spawn(cmd+['serve'], dict(env, FAIL='1')) as dead:
    assert dead.wait(3)!=0 and not select.select([notify], [], [], .1)[0]
    assert not (root/'levels').exists()
  (root/'locker').unlink()
  service(root,cmd,env,notify)
  service(root,cmd,env,notify,4,0)
  service(root,cmd,env,notify,4,2)
  # The fake service has the same basename as hypridle. A foreign
  # compositor cannot acknowledge even when its GetActive reports true.
  shutil.copy(sys.executable,root/'hypridle')
  peer = '''from gi.repository import Gio, GLib
from pathlib import Path
import os
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
name = 'org.freedesktop.ScreenSaver'
bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus','RequestName',
  GLib.Variant('(su)',(name,0)),None,0,3000,None)
xml = '<node><interface name="'+name+'"><method name="GetActive"><arg type="b" direction="out"/></method></interface></node>'
def reply(*args):
  args[-1].return_value(GLib.Variant('(b)',(Path(os.environ['HOME'],'ack').exists(),)))
bus.register_object('/org/freedesktop/ScreenSaver',Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],reply,None,None)
print('registered',flush=True)
GLib.MainLoop().run()
'''
  with spawn([root/'hypridle','-c',peer],env,stdout=subprocess.PIPE) as owner:
    assert owner.stdout.readline()==b'registered\n'
    wayland = dict(env,XDG_SESSION_TYPE='wayland')
    service(root,cmd,wayland,notify,5,0)
    with spawn(cmd+['serve'],dict(wayland, HYPRLAND_INSTANCE_SIGNATURE='other'),stdin=subprocess.PIPE) as proc:
      until(lambda: (root/'locker').exists())
      assert not select.select([notify], [], [], .2)[0]
      proc.stdin.close()
      assert proc.wait(2)!=0
  with spawn(['sleep','30'],env) as main:
    manager.pid = main.pid
    def run(**extra):
      return subprocess.run(cmd+['ready'],env=dict(env,**extra),timeout=3).returncode
    assert run(XDG_SESSION_ID='wrong')!=0 and not (root/'calls').exists()
    assert run(FAIL='1')!=0
    manager.state = 'activating'
    assert run()!=0
    manager.state = 'active'
    assert run()==0
    if cmd[-1]=='session-lock':
      def sleep_request(op, **extra):
        return subprocess.run([cmd[0],'helper','exit',op],env=dict(env,**extra),timeout=4).returncode
      assert sleep_request('suspend',FAIL='1')!=0
      assert sleep_request('hibernate',XDG_SESSION_ID='wrong')!=0
      assert not (root/'sleep-requests').exists()
      assert sleep_request('sleep')==0 and sleep_request('hibernate')==0
      assert (root/'sleep-requests').read_text()=='suspend\nhibernate\n'
    for fail in ('1','0'):
      reader, writer = os.pipe()
      with spawn(cmd+['client'],dict(env,XSS_SLEEP_LOCK_FD=str(writer),FAIL=fail),pass_fds=(writer,)) as client:
        os.close(writer)
        if fail=='1':
          assert not select.select([reader],[],[],.3)[0]
        else:
          assert select.select([reader],[],[],2)[0] and os.read(reader,1)==b''
          assert client.poll() is None
          main.terminate()
          assert client.wait(2)==0
        os.close(reader)


def benchmark(root, cmd, env, manager, notify, seconds):
  calls = root/'calls'
  calls.write_text('')
  levels = root/'levels'
  levels.unlink(missing_ok=True)
  start = resource.getrusage(resource.RUSAGE_CHILDREN)
  with spawn(cmd+['serve'],env,stdin=subprocess.PIPE) as main:
    main.stdin.write(b'X')
    main.stdin.flush()
    assert select.select([notify],[],[],3)[0] and notify.recv(128)==b'READY=1'
    manager.pid = main.pid
    with spawn(cmd+['client'],env) as client:
      until(lambda: levels.exists() and len(levels.read_text().splitlines())>=2 and calls.stat().st_size)
      time.sleep(.3)
      count = len(calls.read_text().splitlines())
      time.sleep(seconds)
      assert client.poll() is None
      polls = len(calls.read_text().splitlines())-count
      private = sum(report(p.pid)[3] for p in (main,client))
      main.stdin.close()
      main.wait(3)
      if 'session-lock' in cmd:
        client.wait(2)
    until(lambda: len(levels.read_text().splitlines())==4)
  end = resource.getrusage(resource.RUSAGE_CHILDREN)
  return dict(systemctl_polls=polls, private_kib=private,
              cpu_ms=1000*(end.ru_utime+end.ru_stime-start.ru_utime-start.ru_stime))


if __name__=='__main__':
  parser=argparse.ArgumentParser()
  parser.add_argument('binary')
  parser.add_argument('--seconds',type=int,default=0)
  parser.add_argument('--runs',type=int,default=3)
  args=parser.parse_args()
  manager=Manager()
  try:
    with tempfile.TemporaryDirectory() as tmp, socket.socket(socket.AF_UNIX,socket.SOCK_DGRAM) as notify:
      root=Path(tmp)
      env=prepare(root)
      notify.bind(env['NOTIFY_SOCKET'])
      cmd=[args.binary,'session-lock']
      if args.seconds:
        legacy=[sys.executable,root/'dotfiles/linux/config/system-settings/session-lock.py']
        compare('lock',dict(python=legacy,rust=cmd),args,lambda c: benchmark(root,c,env,manager,notify,args.seconds))
      else:
        test(root,cmd,env,manager,notify)
  finally:
    manager.loop.quit()
    manager.bus.close_sync(None)
