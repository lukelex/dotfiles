"""Private logind, OpenEffects, NetworkManager and display events. No live actions."""
from contextlib import contextmanager
from gi.repository import Gio, GLib
import json
import os
from pathlib import Path
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

from benchmark import ROOT, bluez

LOGIN = 'org.freedesktop.login1'
SESSION = LOGIN + '.Session'
OBJECT = '/org/freedesktop/login1/session/test'
EFFECTS = 'in.co.funinkina.Effects1'
DAEMON = '/in/co/funinkina/Daemon'
NM = 'org.freedesktop.NetworkManager'
SYSTEMD = 'org.freedesktop.systemd1'
NIGHT = '/org/freedesktop/systemd1/unit/gammastep_2eservice'


class Desktop:
  kind = 'x11'
  state = 'active'
  bypass = False
  night = 'inactive'

  def __init__(self, addr):
    self.bus, self.loop = bluez(addr)
    for name in (LOGIN, 'in.co.funinkina.Daemon', NM, SYSTEMD):
      self.bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
        'RequestName', GLib.Variant('(su)', (name, 0)), None, 0, 3000, None)
    for path, interface, methods in [
      ('/org/freedesktop/login1', LOGIN+'.Manager',
        '<method name="GetSession"><arg type="s"/><arg type="o" direction="out"/></method>'
        '<method name="ListInhibitors"><arg type="a(ssssuu)" direction="out"/></method>'),
      ('/org/freedesktop/systemd1', SYSTEMD+'.Manager',
        '<method name="Subscribe"/><method name="LoadUnit"><arg type="s"/><arg type="o" direction="out"/></method>'),
      (NIGHT, SYSTEMD+'.Unit', '<property name="LoadState" type="s" access="read"/><property name="ActiveState" type="s" access="read"/>'),
      (OBJECT, SESSION, '<property name="Type" type="s" access="read"/><property name="State" type="s" access="read"/>'),
      (DAEMON, EFFECTS, '<method name="GetBypass"><arg type="b" direction="out"/></method>')]:
      xml = f'<node><interface name="{interface}">{methods}</interface></node>'
      self.bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], self.reply, self.get, None)

  def get(self, connection, sender, path, interface, key):
    if path == NIGHT:
      return GLib.Variant('s', 'loaded' if key == 'LoadState' else self.night)
    return GLib.Variant('s', self.kind if key == 'Type' else self.state)

  def reply(self, connection, sender, path, interface, method, params, invocation):
    if method=='GetSession' and params.unpack()==('gone',):
      return invocation.return_dbus_error(LOGIN+'.NoSuchSession','No such session')
    if method == 'Subscribe':
      return invocation.return_value(None)
    if method == 'LoadUnit':
      assert params.unpack() == ('gammastep.service',)
      return invocation.return_value(GLib.Variant('(o)', (NIGHT,)))
    if method == 'ListInhibitors':
      return invocation.return_value(GLib.Variant('(a(ssssuu))', ([('sleep:idle','app','test','block',1,1)],)))
    invocation.return_value(GLib.Variant('(o)', (OBJECT,)) if method == 'GetSession'
                            else GLib.Variant('(b)', (self.bypass,)))

  def close(self):
    self.loop.quit()
    self.bus.close_sync(None)


def executable(path, content):
  path.write_text('#!/bin/sh\n' + content + '\n')
  path.chmod(0o755)


@contextmanager
def child(args, env):
  proc = subprocess.Popen(args, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
  try:
    yield proc
  finally:
    if proc.poll() is None:
      proc.terminate()
      try:
        proc.wait(timeout=4)
      except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
    proc.stdin.close()
    proc.stdout.close()


def line(proc):
  assert select.select([proc.stdout], [], [], 4)[0], 'timeout'
  data = proc.stdout.readline()
  assert data, proc.poll()
  return data.decode().strip()


def idle(binary, root, env, desktop):
  settings = root/'dotfiles/linux/config/system-settings'
  settings.mkdir(parents=True)
  shutil.copy(ROOT.parent.parent/'system-settings/preferences.json',settings)
  for cmd in ['hypridle','xautolock']:
    executable(root/cmd,'echo idle $$\nexec sleep 30')
  executable(root/'xset', 'test "$*" = "s off" || test "$1" = dpms')
  executable(root/'xss-lock', '''test "$*" = "--transfer-sleep-lock --session test -- $HOME/dotfiles/linux/scripts/exit lock" || exit 1
    echo lock $$
    exec sleep 30''')
  executable(root/'systemctl','''echo "$*" >> "$HOME/units"
    case "$2" in
      show-environment) echo "XDG_SESSION_ID=$PREVIOUS" ;;
      show) printf 'LoadState=%s\\nActiveState=inactive\\n' "${RETIRED:-not-found}" ;;
      stop) test "$3" != "$FAIL" ;;
    esac''')
  def start(ok=True,**kwargs):
    calls=root/'units'
    calls.write_text('')
    result=subprocess.run([binary,'session-idle','start'],env=dict(env,XDG_SESSION_ID='test',**kwargs),
                          capture_output=True,timeout=4)
    assert (result.returncode==0)==ok,result.stderr
    return calls.read_text().replace('--user ','').splitlines()
  desktop.kind='wayland'
  assert start(False,PREVIOUS='live')==['show-environment']
  calls=start(PREVIOUS='gone',RETIRED='loaded')
  assert calls[1:3]==['stop dotfiles-lock.service','stop dotfiles-idle.service']
  assert calls[4]=='stop xautolock.service' and calls[5].startswith('unset-environment DISPLAY ')
  assert calls[6].startswith('import-environment HYPRLAND_INSTANCE_SIGNATURE ') and calls[-1]=='start dotfiles-idle.service'
  calls=start(PREVIOUS='test')
  assert 'stop dotfiles-lock.service' not in calls and 'stop xautolock.service' not in calls
  assert start(False,FAIL='dotfiles-idle.service')[-1]=='stop dotfiles-idle.service'
  assert start(False,RETIRED='loaded',FAIL='xautolock.service')[-1]=='stop xautolock.service'
  desktop.state='closing'
  assert not start(False)
  (root/'systemctl').unlink()
  for kind in ('x11', 'wayland'):
    desktop.kind, desktop.state = kind, 'online'
    with child([binary,'session-idle'],dict(env, XDG_SESSION_TYPE=kind, XDG_SESSION_ID='test')) as proc:
      children = dict(line(proc).split() for _ in range(2 if kind == 'x11' else 1))
      if kind == 'x11':
        os.kill(int(children['lock']), signal.SIGTERM)
        assert proc.wait(timeout=3) != 0, 'child loss must restart unit'
      else:
        desktop.state = 'closing'
        desktop.bus.emit_signal(None, OBJECT, 'org.freedesktop.DBus.Properties', 'PropertiesChanged',
          GLib.Variant('(sa{sv}as)', (SESSION, {}, ['State'])))
        assert proc.wait(timeout=3) == 0
      for pid in children.values():
        assert not Path('/proc',pid).exists()


def timezone(binary,root,env):
  executable(root/'nmcli','echo "${TYPE:-wifi}"')
  executable(root/'nordvpn','echo "Status: ${STATUS:-Disconnected}"')
  executable(root/'curl','''echo lookup >> "$HOME/actions"
  test -z "$CONNECT" || touch "$HOME/connected"
  echo '{"success":true,"timezone":{"id":"Europe/Oslo"}}' ''')
  executable(root/'timedatectl','''case "$1" in
    show) if test -e "$HOME/zone"; then cat "$HOME/zone"; else echo CET; fi ;;
    set-timezone) echo "$2" > "$HOME/zone";;
    *) exit 1;;
  esac''')
  def run(*args,**extra):
    return json.loads(subprocess.check_output([binary,'timezone',*args],env=dict(env,**extra),timeout=4))
  for extra in [dict(TYPE='wireguard'),dict(TYPE='vpn'),dict(STATUS='Connecting')]:
    assert run('check',**extra)=={'safe':False}
  assert not (root/'actions').exists()
  if not run('safe')['safe']: # A real tunnel on the host must still veto the fixture.
    return
  assert run('check')==dict(safe=True,current='CET',zone='Europe/Oslo')
  executable(root/'nmcli','if test -f "$HOME/connected"; then echo vpn; else echo wifi; fi')
  assert run('check',CONNECT='1')=={'safe':False}
  (root/'connected').unlink()
  assert 'error' in run('apply','Europe/Oslo','UTC')
  assert 'error' in run('apply','Europe/Copenhagen','CET')
  assert not (root/'zone').exists()
  assert run('apply','Europe/Oslo','CET')==dict(safe=True,applied='Europe/Oslo')


def probes(binary, root, env, desktop):
  executable(root/'ddcutil', '''case "$1" in
    detect) printf 'Display 1\\n I2C bus: /dev/i2c-3\\nDisplay 2\\n I2C bus: /dev/i2c-5\\n' ;;
    --bus=3) echo 'current value = 30, max value = 100' ;;
    --bus=5) echo 'current value = 45, max value = 100' ;;
    *) exit 1 ;;
  esac''')
  executable(root/'light', 'echo 21.33')
  executable(root/'systemctl', 'exit 1')
  executable(root/'systemd-inhibit', 'exit 1')
  executable(root/'nordvpn', 'test "$*" = status && echo "Status: Disconnected"')
  executable(root/'headsetcontrol', """echo '{"devices":[]}'""")
  executable(root/'openeffectsctl', 'exit 9')
  sock = root/'hypr/test/.socket2.sock'
  sock.parent.mkdir(parents=True,exist_ok=True)
  with socket.socket(socket.AF_UNIX) as server, socket.socket(socket.AF_UNIX) as i3:
    i3.bind(str(root/'i3'))
    i3.listen()
    i3.settimeout(3)
    env = dict(env, I3SOCK=str(root/'i3'))
    server.bind(str(sock))
    server.listen()
    server.settimeout(3)
    with child([binary,'serve'],env) as proc:
      assert json.loads(line(proc))['event'] == 'ready'
      for module in ['vpn','open-effects','headset','power-profile','displays',
                     'system','night-light','inhibitors','brightness','i3-mode','i3-layout','timezone-safety']:
        def send(op, seq=1):
          proc.stdin.write((json.dumps(dict(module=module,generation=1,op=op,data={'id':seq}))+'\n').encode())

        def receive(event='data'):
          message = json.loads(line(proc))
          assert message['module']==module and message['event']==event, message
          return message['data']

        send('start')
        if module == 'displays':
          assert receive() == 'ready'
          with server.accept()[0] as peer:
            peer.sendall(b'workspace>>2\nmonitorad')
            peer.sendall(b'dedv2>>4,DP-1,Fixture\nmonitorremoved>>DP-2\n')
            assert receive()=='changed'
            store=Path(env['DOTFILES_MONITOR_PROFILES'])
            store.with_suffix('.tmp').write_text('{}')
            store.with_suffix('.tmp').replace(store)
            assert receive()=='changed'
            send('stop')
            receive('stopped')
          continue
        send('request')
        if module.startswith('i3-'):
          with i3.accept()[0] as peer:
            kind = (12 if module=='i3-mode' else 4).to_bytes(4,sys.byteorder)
            assert peer.recv(14,socket.MSG_WAITALL)==b'i3-ipc'+bytes(4)+kind
            data = dict(name='resize') if module=='i3-mode' else dict(layout='tabbed',nodes=[
              dict(id=83,focused=True,type='con',name='private title')])
            body = json.dumps(data).encode()
            peer.sendall(b'i3-ipc'+len(body).to_bytes(4,sys.byteorder)+kind+body)
            assert json.loads(receive()['text']) == (dict(name='resize') if module=='i3-mode' else dict(id='83',layout='tabbed'))
          send('stop')
          receive('stopped')
          continue
        first=receive()
        assert first['id']==1
        if module == 'vpn':
          assert first['text']=='Status: Disconnected'
          desktop.bus.emit_signal(None,'/org/freedesktop/NetworkManager',NM,'StateChanged',GLib.Variant('(u)',(70,)))
          assert receive()['text']==first['text']
        elif module == 'open-effects':
          assert first['text']=='passthrough off (effects active)'
          desktop.bypass=True
          desktop.bus.emit_signal(None,DAEMON,EFFECTS,'BypassChanged',GLib.Variant('(b)',(True,)))
          assert receive()['text']=='passthrough on (all effects bypassed)'
          # No retry timer is armed while absent. The owner signal must
          # restart sampling even when the old deadline was cleared.
          for method, expected in [('ReleaseName', 1), ('RequestName', 0)]:
            name = 'in.co.funinkina.Daemon'
            params = GLib.Variant('(s)', (name,)) if expected else GLib.Variant('(su)', (name, 0))
            desktop.bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus',
                                  'org.freedesktop.DBus', method, params, None, 0, 3000, None)
            assert receive()['code'] == expected
        elif module == 'headset':
          assert json.loads(first['text'])=={'devices':[]}
        elif module == 'system':
          assert len(json.loads(first['text'])['status'].split('\n'))==4
        elif module == 'night-light':
          assert first['text']=='LoadState=loaded\nActiveState=inactive'
          desktop.night='active'
          desktop.bus.emit_signal(None,NIGHT,'org.freedesktop.DBus.Properties','PropertiesChanged',
            GLib.Variant('(sa{sv}as)',(SYSTEMD+'.Unit',{},['ActiveState'])))
          assert receive()['text']=='LoadState=loaded\nActiveState=active'
        elif module == 'inhibitors':
          assert json.loads(first['text'])==[{'what':'sleep:idle'}]
        elif module == 'timezone-safety':
          assert isinstance(json.loads(first['text'])['safe'],bool)
          executable(root/'nordvpn','echo "Status: Connecting"')
          desktop.bus.emit_signal(None,'/org/freedesktop/NetworkManager',NM,'DeviceAdded',
            GLib.Variant('(o)',('/org/freedesktop/NetworkManager/Devices/1',)))
          assert json.loads(receive()['text'])=={'safe':False}
        elif module == 'brightness':
          assert first['text']=='37'
          executable(root/'ddcutil','exit 1')
        else:
          assert first['code'] or first['text'].splitlines()[0] in ('true','false')
        send('request',3)
        send('request',2)
        second=receive()
        assert second['id']==3
        if module=='brightness':
          assert second['text']=='21'
        send('stop')
        receive('stopped')


def displays(binary,root,env):
  # Keep real locking, store validation, guard recovery and process supervision.
  # Replace every command that could reach a real display.
  hooks=root/'dotfiles/linux/config/autorandr'
  hooks.mkdir(parents=True,exist_ok=True)
  executable(hooks/'block','exit 0')
  executable(hooks/'postswitch','exit 0')
  executable(root/'autorandr','''case "$1" in
    --config) printf 'output DP-1\\nmode 1920x1080\\n';;
    --fingerprint) echo "DP-1 aabb";;
    --load) sed -n 's/^mode //p' "$XDG_CONFIG_HOME/autorandr/trial/config" > "$XDG_CONFIG_HOME/../restored";;
    *) exit 1;;
  esac''')
  executable(root/'xrandr',"printf 'DP-1 connected\\n  1920x1080 60*\\n'")
  store=Path(env['DOTFILES_MONITOR_PROFILES'])
  # Keep the config path in argv, just like the managed native tool.
  (root/'kanshi').write_text('''#!/usr/bin/python3
import os,time
with open(os.environ["HOME"]+"/children","a") as f: print(os.getpid(),file=f)
time.sleep(60)
''')
  (root/'kanshi').chmod(0o755)
  def until(check):
    end=time.monotonic()+5
    while not check():
      assert time.monotonic()<end, 'timed out waiting for watcher'
      time.sleep(.02)

  for kind in ['x11','wayland']:
    local=dict(env,XDG_SESSION_TYPE=kind,XDG_CONFIG_HOME=str(root/'.config'))
    store.write_text(json.dumps(dict(version=1,automatic=True,profiles=[])))
    cmd=[binary,'displays']
    with child(cmd,local) as proc:
      if kind=='x11':
        until(lambda: any(root.glob('dotfiles-monitors-*/automation-error')))
        runtime=next(root.glob('dotfiles-monitors-*/automation-error')).parent
        assert (root/'.config/autorandr/block').resolve()==hooks/'block'
        assert json.loads((runtime/'automation-error').read_text())==''
        assert subprocess.run(cmd,env=local,timeout=2).returncode==0
        sys.path.insert(0,str(ROOT.parent.parent/'system-settings'))
        from test_monitors import output
        (runtime/'pending').write_text(json.dumps(dict(monotonicDeadline=time.monotonic()-.1,
          before=[output(mode='2560x1440')],token='expired')))
        until(lambda: (runtime/'restored').exists() and not (runtime/'pending').exists())
        assert (runtime/'restored').read_text().strip()=='2560x1440'
      else:
        def pids():
          return (root/'children').read_text().split() if (root/'children').exists() else []
        until(lambda: len(pids())==1 and Path('/proc',pids()[0],'stat').read_text().split()[3]==str(proc.pid))
        # Let the initial startup check complete so we exercise a later exit.
        time.sleep(.25)
        os.kill(int(pids()[0]),signal.SIGTERM)
        until(lambda: len(pids())==2)
        store.write_text(json.dumps(dict(version=1,automatic=False,profiles=[])))
        until(lambda: not list(root.glob('dotfiles-monitors-*/kanshi-pid')))
      proc.terminate()
      assert proc.wait(timeout=4)==0
      if kind=='wayland':
        assert all(not Path('/proc',pid).exists() for pid in pids())


if __name__=='__main__':
  from hypr_socket import compositor, empty_desktop
  addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
  desktop=Desktop(addr)
  try:
    with tempfile.TemporaryDirectory() as tmp, compositor(tmp,empty_desktop,'test'):
      root=Path(tmp)
      env=dict(HOME=tmp,PATH=tmp+':/usr/bin:/bin',XDG_RUNTIME_DIR=tmp,XDG_CONFIG_HOME=tmp,
        XDG_SESSION_TYPE='wayland',HYPRLAND_INSTANCE_SIGNATURE='test',PYTHONDONTWRITEBYTECODE='1',
        DBUS_SYSTEM_BUS_ADDRESS=addr,DBUS_SESSION_BUS_ADDRESS=addr,DOTFILES_MONITOR_PROFILES=str(root/'profiles.json'))
      idle(sys.argv[1],root,env,desktop)
      timezone(sys.argv[1],root,env)
      probes(sys.argv[1],root,env,desktop)
      displays(sys.argv[1],root,env)
  finally:
    desktop.close()
