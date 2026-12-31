"""Isolated before/after costs. See plans/quickshell-rust.md for invocation."""
import argparse
import json
import os
from pathlib import Path
import resource
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

from benchmark import ROOT, RUST, compare, report
from network import isolate
from notifications import notifications
from services import Desktop, child, executable, line

SETTINGS = ROOT.parent.parent / 'system-settings'
AUDIO = Path(os.getenv('QS_TEST_AUDIO', RUST.with_name('qs-audio')))


def cpu():
  usage = resource.getrusage(resource.RUSAGE_CHILDREN)
  return (usage.ru_utime + usage.ru_stime) * 1000


def resident(cmd, env, seconds):
  start = cpu()
  with child(cmd, env) as proc:
    time.sleep(.8)
    before = report(proc.pid)[0]
    time.sleep(seconds)
    assert proc.poll() is None
    after, _, pss, own = report(proc.pid)
    if 'session-idle.py' in str(cmd):
      proc.send_signal(signal.SIGINT)  # run the Python owner's child cleanup
    else:
      proc.terminate()
    proc.wait(5)
  return dict(total_cpu_ms=cpu()-start, warm_main_ms=(after-before)/1e6, pss_kib=pss, private_kib=own)


def request(proc, module, op, seq=0):
  proc.stdin.write((json.dumps(dict(module=module, generation=1, op=op, data={'id':seq}))+'\n').encode())


def batch(cmd, env, count, payload=None):
  start = cpu()
  begin = time.monotonic()
  if isinstance(cmd, str):
    with child([RUST,'serve'],env) as proc:
      assert json.loads(line(proc))['event']=='ready'
      baseline = report(proc.pid)[3]
      request(proc,cmd,'start')
      for seq in range(1,count+1):
        request(proc,cmd,'request',seq)
        sample = json.loads(line(proc))['data']
        assert sample['id']==seq and (sample['code']==0 or cmd=='power-profile'), sample
      own = report(proc.pid)[3]-baseline
      proc.stdin.close()
      assert proc.wait(5)==0
  else:
    own = 0
    for _ in range(count):
      run = subprocess.run(cmd,env=env,capture_output=True,timeout=6,input=payload)
      assert run.returncode==0 or cmd[-1]=='status' and 'performance-profile' in str(cmd[-2])
  return dict(cpu_ms=(cpu()-start)/count, wall_ms=(time.monotonic()-begin)*1000/count,
              persistent_delta_kib=own)


def page(native, env):
  # One initial snapshot and then only timers/invalidations. No layout writes.
  start = cpu()
  reads = 0
  with child([RUST,'serve'] if native else ['sleep','15'],env) as proc:
    if native:
      assert json.loads(line(proc))['event']=='ready'
      request(proc,'displays','start')
      assert json.loads(line(proc))['data']=='ready'
    end = time.monotonic()+6.5
    while time.monotonic()<end:
      helper=[RUST,'monitors'] if native else [sys.executable,SETTINGS/'monitors.py']
      snapshot = subprocess.check_output([*helper,'snapshot'],env=env,timeout=3)
      assert json.loads(snapshot)['session']=='wayland'
      reads += 1
      remaining = max(0,end-time.monotonic())
      if select.select([proc.stdout],[],[],remaining if native else min(remaining,2))[0]:
        assert native and json.loads(line(proc))['data']=='changed'
  return dict(cpu_ms=cpu()-start,reads=reads)


def startup(root,args):
  addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
  desktop=Desktop(addr)
  desktop.kind='x11'
  path=root/'preferences.json'
  data=json.loads((SETTINGS/'preferences.json').read_text())
  data['storage']['usbAutomount']=False
  path.write_text(json.dumps(data))
  env=dict(HOME=str(root),PATH=f'{root}:/usr/bin:/bin',XDG_RUNTIME_DIR=str(root),
           DBUS_SYSTEM_BUS_ADDRESS=addr,DBUS_SESSION_BUS_ADDRESS=addr,DOTFILES_PREFERENCES=str(path),
           XDG_SESSION_TYPE='x11',XDG_SESSION_ID='test')
  executable(root/'systemctl','''case "$2" in
    show-environment) echo XDG_SESSION_ID=test ;;
    show) printf 'LoadState=not-found\\nActiveState=inactive\\n' ;;
  esac''')
  executable(root/'loginctl','printf "Type=x11\\nState=active\\n"')
  try:
    for name,op in [('session-idle','check'),('session-idle','start'),('usb-storage','startup')]:
      compare(name+'-'+op,dict(legacy=[sys.executable,'-B',SETTINGS/(name+'.py'),op],
        rust=[RUST,name,op]),args,lambda cmd:batch(cmd,env,8))
    executable(root/'lsblk','''echo '{"blockdevices":[{"type":"disk","tran":"usb","children":[{"type":"part","path":"/dev/fixture"}]}]}' ''')
    executable(root/'udisksctl','test "$*" = "mount --block-device /dev/fixture"')
    # Measure actual transitions. The fake daemon is a separate process, as
    # in production; each measured disable first gets its own managed process.
    (root/'udiskie').write_text('#!/usr/bin/python3\nimport time\ntime.sleep(10)\n')
    (root/'udiskie').chmod(0o755)
    for action,reset in [('on','off'),('off','on')]:
      def transition(cmd):
        other=[*cmd[:-1],reset]
        if reset=='on':
          subprocess.run(other,env=env,check=True,timeout=3)
        try:
          return batch(cmd,env,1)
        finally:
          if reset=='off':
            subprocess.run(other,env=env,check=True,timeout=3)
      compare('usb-'+action,dict(legacy=[sys.executable,'-B',SETTINGS/'usb-storage.py','automount',action],
              rust=[RUST,'usb-storage','automount',action]),args,transition)
    with child([shutil.which('Xvfb'),'-displayfd','1','-nolisten','tcp','-noreset'],env) as server:
      number=line(server)
      assert number.isdecimal()
      env['DISPLAY']=':'+number
      def measure(cmd):
        assert server.poll() is None
        with tempfile.TemporaryDirectory(dir=root) as runtime:
          return resident(cmd,dict(env,XDG_RUNTIME_DIR=runtime),args.seconds)
      compare('keyboard-repeat',dict(legacy=[ROOT.parents[2]/'scripts/keyboard-repeat'],
        rust=[RUST,'keyboard-repeat']),args,measure)
  finally:
    desktop.close()


def locking(root,args,address):
  scripts=ROOT.parents[2]/'scripts'
  binary=Path(os.getenv('QS_TEST_RUST_BACKEND',RUST))
  prefs=root/'preferences.json'
  data=json.loads((SETTINGS/'preferences.json').read_text())
  data['idle'].update(deferFullscreen=True,deferMicrophone=True,deferCamera=False)
  prefs.write_text(json.dumps(data))
  linux=root/'dotfiles/linux'
  linux.mkdir(parents=True)
  (linux/'variables.env').write_text('LUCIDE_PATH=$HOME/dotfiles/linux/config/lucide/svg\n')
  release=linux/'config/quickshell/backend/target/release'
  release.mkdir(parents=True)
  (release/'qs-backend').symlink_to(binary.resolve())
  env=dict(HOME=str(root),PATH=f'{root}:/usr/bin:/bin',XDG_SESSION_TYPE='wayland',
           XDG_RUNTIME_DIR=str(root),HYPRLAND_INSTANCE_SIGNATURE='fixture',DBUS_SESSION_BUS_ADDRESS=address,
           DOTFILES_PREFERENCES=str(prefs))
  for name,body in {
    'qs':'echo "$*" >> "$HOME/dismissed"',
    'notify-send':'echo "$*" > "$HOME/warning"',
    'u_exit':'echo "$*" >> "$HOME/locked"',
    'wpctl':'''if [ -e "$HOME/recording" ]; then echo 'node.state = "running"'; fi''',
    'hyprctl':'''echo '{"fullscreen":0}' ''',
    'xprop':'''if [ "$1" = -root ]; then echo "_NET_ACTIVE_WINDOW(WINDOW): window id # 0x14"
      else echo "_NET_WM_STATE(ATOM) = _NET_WM_STATE_FULLSCREEN"; fi''',
    'xrandr':'''printf 'DP-1 connected primary 40x24+0+0\\nDP-2 connected 16x32+40+0\\n' ''',
    'i3lock':'echo "$@" > "$HOME/locker"',
  }.items():
    executable(root/name,body)
  native=[binary,'autolocking']
  wrapper=[scripts/'autolocking']
  def invoke(cmd, *params, local=env):
    return subprocess.check_output([*cmd,*params],env=local,timeout=5,stderr=subprocess.PIPE)
  for cmd in [wrapper,native]:
    invoke(cmd,'warn','10')
    assert 'Screen will lock in 10 seconds' in (root/'warning').read_text()
    (root/'warning').unlink()
    (root/'recording').touch()
    invoke(cmd,'warn','60')
    assert not (root/'warning').exists() and 'dismissTag lock-warning' in (root/'dismissed').read_text()
    (root/'recording').unlink()
    invoke(cmd,'lock')
    assert (root/'locked').read_text()=='lock\n'
    (root/'locked').unlink()
  invoke(native,'lock',local=dict(env,XDG_SESSION_TYPE='x11'))
  assert not (root/'locked').exists()
  (root/'fullscreen').touch()
  with child([*native,'lock'],env) as waiting:
    end=time.monotonic()+2
    while not (root/'checked').exists():
      assert time.monotonic()<end and waiting.poll() is None
      time.sleep(.01)
    invoke(native,'clear-warning')
    assert waiting.wait(timeout=2)==0 and not (root/'locked').exists()
  picture=root/'wallpaper.png'
  invoke(['convert','-size','80x48','gradient:red-blue',picture])
  backdrop=[binary,'session-lock','backdrop',picture]
  launcher=['env','QS_LOCK_BACKEND=rust',scripts/'blurlock']
  legacy_image=[scripts/'blurlock','-d',picture]
  invoke(legacy_image)
  cache=root/'.cache/i3lock/img'
  original=next(p for p in cache.glob('*.png') if 'x' not in p.name)
  fresh=Path(invoke(backdrop).decode().strip())
  invoke(launcher)
  assert f'--image {fresh} ' in (root/'locker').read_text()
  assert invoke(['identify','-format','%wx%h',fresh])==b'56x32'
  def rgb(path):
    return invoke(['convert',path,'-depth','8','rgb:-'])
  assert rgb(fresh)==rgb(original)
  if args.runs:
    for name,commands in [
      ('idle-warning',dict(wrapper=[*wrapper,'warn','10'],rust=[*native,'warn','10'])),
      ('idle-resume',dict(wrapper=[*wrapper,'clear-warning'],rust=[*native,'clear-warning'])),
      ('x11-backdrop-cached',dict(legacy=legacy_image,rust=[*launcher,'-d',picture]))]:
      compare(name,commands,args,lambda cmd:batch(cmd,env,8))
  executable(root/'convert','exit 1')
  assert invoke(backdrop).decode().strip()==str(fresh)
  picture.write_bytes(b'changed')
  assert subprocess.run(backdrop,env=env,capture_output=True,timeout=4).returncode!=0
  invoke(launcher)
  assert '--color 000000' in (root/'locker').read_text() and '--nofork' in (root/'locker').read_text()
  assert len(list(cache.glob('*.png')))==4


def widgets(root,args):
  from gi.repository import Gio, GLib
  from services import NM
  addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
  desktop=Desktop(addr)
  def prop(bus,sender,path,iface,name):
    if name=='ActiveConnections':
      return GLib.Variant('ao',['/active'])
    return GLib.Variant('s','Test' if name=='Id' else '802-11-wireless')
  for obj,iface,properties in [('/org/freedesktop/NetworkManager',NM,[('ActiveConnections','ao')]),
                               ('/active',NM+'.Connection.Active',[('Type','s'),('Id','s')])]:
    body=''.join(f'<property name="{k}" type="{v}" access="read"/>' for k,v in properties)
    xml=f'<node><interface name="{iface}">{body}</interface></node>'
    desktop.bus.register_object(obj,Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],None,prop,None)
  try:
    widget_checks(root,args,addr)
  finally:
    desktop.close()


def widget_checks(root,args,addr):
  scripts=ROOT.parents[2]/'scripts'
  binary=Path(os.getenv('QS_TEST_RUST_BACKEND',RUST))
  path=root/'preferences.json'
  data=json.loads((SETTINGS/'preferences.json').read_text())
  data['notifications']['lockScreenPrivacy']='redact'
  data['lockScreen'].update(showNotificationPreviews=True,personalDetails='all displays')
  path.write_text(json.dumps(data))
  env=dict(HOME=str(root),USER='fixture',PATH=f'{root}:/usr/bin:/bin',DBUS_SYSTEM_BUS_ADDRESS=addr,
           DOTFILES_PREFERENCES=str(path),XDG_STATE_HOME=str(root),
           XDG_RUNTIME_DIR=str(root),HYPRLAND_INSTANCE_SIGNATURE='fixture')
  state=root/'dotfiles'
  state.mkdir()
  records=[dict(appName='Example',summary='Sensitive title',time=1)]
  (state/'notifications.conf').write_text('doNotDisturb=true\nhistoryJson='+json.dumps(json.dumps(records))+'\n')
  cache=root/'.cache/weather'
  cache.mkdir(parents=True)
  (cache/'current.json').write_text('{"weather":[{"description":"Clear"}],"main":{"temp":12.3}}')
  for name,body in {
    'upower':'''if [ "$1" = -e ]; then echo /battery/BAT0; else
      printf 'state: discharging\\npercentage: 73%%\\ntime to empty: 4 hours\\n'; fi''',
    'wpctl':'''if [ "$1" = inspect ]; then echo 'node.state = "running"'; else echo 'Volume: 0.42'; fi''',
    'fuser':'exit 1', 'nmcli':'echo Test:wifi', 'nordvpn':'echo "Status: Connected"',
    'faillock':'''printf '2026-01-01 10:20:30 TTY\\n2026-01-01 10:20:31 TTY\\n' ''',
    'playerctl':'''case "$*" in
      status) echo Paused ;;
      *artUrl*) echo "file://$HOME/art.png" ;;
      *status*) printf 'Paused\\037Title\\037Artist\\n' ;;
      *title*) echo Title ;;
      *artist*) echo Artist ;;
    esac''',
    'hyprctl':'''echo '{"keyboards":[{"main":true,"active_keymap":"Example","capsLock":true,"numLock":true}]}' ''',
  }.items():
    executable(root/name,body)
  template=(SETTINGS.parent/'hypr/hyprlock.conf').read_text().replace('@LOCK_BRIGHTNESS@','0.58')
  def check(name,cmds,payload=None):
    results=[subprocess.check_output(cmd,env=env,input=payload,timeout=5).strip() for cmd in cmds.values()]
    assert results[0] and results[0]==results[1],name
    if args.runs:
      def measure(cmd):
        if name=='notifications':
          subprocess.check_output(cmd,env=env,timeout=5)
        return batch(cmd,env,10,payload)
      compare('lock-'+name,cmds,args,measure)
  check('render',dict(legacy=[sys.executable,SETTINGS/'lock-screen.py'],rust=[binary,'session-lock','render']),template.encode())
  native=subprocess.check_output([binary,'session-lock','template'],env=env,input=template,text=True)
  assert 'session-lock notifications' in native and 'session-lock privacy' in native and 'input-field {' in native
  assert 'session-lock layout' in native and 'session-lock locks' in native and 'hyprctl devices' not in native
  raw=(SETTINGS.parent/'hypr/hyprlock.conf').read_text()
  assert 'cmd[update:60000] date ' in native and 'fingerprint {' not in native
  executable(root/'fprintd-list','printf "Using device /fixture\\n - #1: right-index-finger\\n"')
  executable(root/'magick','echo 0.72')
  (root/'wallpaper.png').touch()
  (state/'color-scheme').write_text('light\n')
  executable(root/'hyprctl','''echo '[{"focused":true,"name":"DP-1","height":1920,"width":1080}]' ''')
  rendered=subprocess.check_output([binary,'session-lock','template'],env=env,input=raw,text=True)
  for item in ['monitor = DP-1','size = 440','position = -16, 0','brightness = 0.5800',
               'fingerprint {','retry_delay = 250','hide_input = true','rgba(32, 36, 42,']:
    assert item in rendered,item
  executable(root/'fprintd-list','echo "Using device /fixture"')
  assert 'fingerprint {' not in subprocess.check_output([binary,'session-lock','template'],env=env,input=raw,text=True)
  (root/'magick').unlink()
  (root/'wallpaper.png').unlink()
  config=state/'linux/config'
  release=config/'quickshell/backend/target/release'
  release.mkdir(parents=True)
  (release/'qs-backend').symlink_to(binary.resolve())
  (state/'linux/scripts').symlink_to(scripts)
  (config/'hypr').symlink_to(SETTINGS.parent/'hypr')
  (config/'system-settings').symlink_to(SETTINGS)
  def launcher(kind):
    return ['env','QS_LOCK_BACKEND='+kind,scripts/'hyprlock','--render',root/kind]
  for kind in ('legacy','rust'):
    subprocess.run(launcher(kind),env=env,timeout=5,check=True)
  def static(kind):
    return [line for line in (root/kind).read_text().splitlines()
            if 'cmd[update:' not in line and 'reload_cmd =' not in line]
  assert static('legacy')==static('rust') and 'session-lock notifications' in (root/'rust').read_text()
  if args.runs:
    compare('lock-launcher',dict(legacy=launcher('legacy'),rust=launcher('rust')),args,lambda cmd:batch(cmd,env,6))
  (state/'color-scheme').unlink()
  executable(root/'hyprctl','''echo '{"keyboards":[{"main":true,"active_keymap":"Example","capsLock":true,"numLock":true}]}' ''')
  for name in ['battery','network','vpn','audio','media','privacy','dnd','weather','security','locks','layout']:
    if name in ('locks','layout'):
      legacy=['bash','-c',next(s.split('] ',1)[1] for s in template.splitlines()
        if 'hyprctl devices' in s and ('.capsLock' if name=='locks' else '.active_keymap') in s)]
    else:
      legacy=[scripts/'lock-status',name]
    check(name,dict(legacy=legacy,rust=[binary,'session-lock',name]))
  check('notifications',dict(legacy=[scripts/'lock-notifications'],rust=[binary,'session-lock','notifications']))
  for name in ['greeting','quote','battery-ring']:
    commands=dict(legacy=[scripts/('lock-'+name)],rust=[binary,'session-lock',name])
    check(name,commands)
    if name=='battery-ring':
      images=[Path(subprocess.check_output(cmd,env=env,text=True).strip()).read_bytes() for cmd in commands.values()]
      assert images[0]==images[1] and b'73%' in images[1]
  (root/'art.png').write_bytes(b'fixture')
  executable(root/'magick','''for last do :; done
    echo converted >> "$HOME/conversions"
    cat "$HOME/art.png" > "${last#PNG32:}"''')
  art=[binary,'session-lock','media-art']
  check('media-art',dict(legacy=[scripts/'lock-media-art'],rust=art))
  before=(root/'conversions').read_text()
  subprocess.check_output(art,env=env)
  assert (root/'conversions').read_text()==before
  (root/'art.png').write_bytes(b'replacement')
  assert Path(subprocess.check_output(art,env=env,text=True).strip()).read_bytes()==b'replacement'
  (root/'magick').unlink()
  svg=root/'.cache/dotfiles/lock-notifications.svg'
  assert 'Content hidden' in svg.read_text() and 'Sensitive title' not in svg.read_text()
  path.write_text('{')
  subprocess.check_call([binary,'session-lock','notifications'],env=env,stdout=subprocess.DEVNULL)
  assert '<text' not in svg.read_text()


def weather(root,args):
  linux=root/'dotfiles/linux'
  linux.mkdir(parents=True)
  (linux/'variables.env').touch()
  path=root/'preferences.json'
  data=json.loads((SETTINGS/'preferences.json').read_text())
  data['weather']=dict(locationMode='automatic',city='Test',units='metric')
  path.write_text(json.dumps(data))
  env=dict(HOME=str(root),PATH=f'{root}:/usr/bin:/bin',OPEN_WEATHER_API_KEY='fixture',
           DOTFILES_PREFERENCES=str(path))
  today=int(time.time())//86400*86400
  slot=dict(main=dict(temp=12,temp_min=8,temp_max=15,feels_like=10,humidity=50),
            weather=[dict(id=800,icon='01d',description='clear',main='Clear')])
  current=dict(slot,cod=200,dt=today,name='Test',sys=dict(country='XX'),timezone=0,wind=dict(speed=3))
  forecast=dict(cod='200',city=dict(timezone=0),list=[dict(slot,dt=today+h*10800) for h in range(40)])
  (root/'current').write_text(json.dumps(current))
  (root/'forecast').write_text(json.dumps(forecast))
  executable(root/'curl','''case "$*" in
    *ipwho.is) echo '{"city":"Test"}' ;;
    */weather) cat "$HOME/current" ;;
    */forecast) cat "$HOME/forecast" ;;
    *) exit 1 ;;
  esac''')
  for action,extra in [('refresh',['--refresh']),('cached',[])]:
    commands=dict(legacy=[ROOT.parent/'scripts/weather','snapshot',*extra],rust=[RUST,'weather','snapshot',*extra])
    def result(cmd):
      snapshot=json.loads(subprocess.check_output(cmd,env=env))
      assert not snapshot['stale']
      return {k:v for k,v in snapshot.items() if not k.endswith('At')}
    assert result(commands['legacy'])==result(commands['rust'])
    compare('weather-'+action,commands,args,lambda cmd:batch(cmd,env,10))


def power(root,args,address):
  linux=root/'dotfiles/linux'
  linux.mkdir(parents=True)
  (linux/'variables.env').write_text('LUCIDE_PATH=/icons\n')
  (linux/'scripts').symlink_to(ROOT.parents[2]/'scripts')
  shutil.copy(SETTINGS/'preferences.json',root)
  env=dict(HOME=str(root),PATH=f'{root}:/usr/bin:/bin',XDG_RUNTIME_DIR=str(root),DBUS_SESSION_BUS_ADDRESS=address,DBUS_SYSTEM_BUS_ADDRESS='unix:path='+str(root/'absent'),
           DOTFILES_PREFERENCES=str(root/'preferences.json'))
  executable(root/'upower','''if [ "$1" = -e ]; then echo /battery/BAT0; else
    printf 'state: discharging\\npercentage: 73.5%%\\n'; fi''')
  executable(root/'ddcutil','''case "$1 $2" in
    "detect ") printf 'Display 1\\nI2C bus: /dev/i2c-3\\n' ;;
    "--bus=3 setvcp") test "$4" = 60 ;;
    "--bus=3 getvcp") echo 'current value = 59' ;;
    *) exit 1 ;;
  esac''')
  executable(root/'notify-send','exit 0')
  executable(root/'busctl','exit 1')
  executable(root/'u_performance-profile','test "$1" = prev')
  for name,command,extra in [('battery',['warn'],['discharging','73.5']),
                             ('battery',['lower-profile'],[]),
                             ('battery',['power','unplugged','73'],[]),
                             ('brightness',['set','60'],[])]:
    compare(name+'-'+command[0],dict(legacy=[ROOT.parent/'scripts'/name,*command],
      rust=[RUST,name,*command,*extra]),args,lambda cmd:batch(cmd,env,20))


def settings(root,args):
  path=root/'preferences.json'
  shutil.copy(SETTINGS/'preferences.json',path)
  env=dict(HOME=str(root),PATH=f'{root}:/usr/bin:/bin',XDG_SESSION_TYPE='wayland',
           XDG_RUNTIME_DIR=str(root),HYPRLAND_INSTANCE_SIGNATURE='fixture',DOTFILES_PREFERENCES=str(path))
  for cmd in ['hyprctl','hypridle','gammastep']:
    executable(root/cmd,'exit 0')
  executable(root/'pacat','printf "%s\\n" "$@" && cat')
  for channel in ['mono','left','right']:
    legacy=[sys.executable,ROOT.parent/'speaker-test.py','fixture',channel]
    native=[RUST,'speaker-test','fixture',channel]
    assert subprocess.check_output(legacy,env=env)==subprocess.check_output(native,env=env)
  compare('speaker',dict(python=legacy,rust=native),args,lambda cmd:batch(cmd,env,15))
  profile=root/'fixture.json'
  profile.write_text('{"format":"dotfiles-settings-v1","values":{"input.repeatRate":35}}')
  compare('profile-preview',dict(python=[sys.executable,SETTINGS/'profiles.py','preview',profile.as_uri(),'[]'],
    rust=[RUST,'settings','profiles','preview',profile.as_uri(),'[]']),args,lambda cmd:batch(cmd,env,15))
  for command in [['describe'],['patch','{"input.repeatRate":35}'],['apply','input'],['run-idle'],['run-night-light']]:
    compare('settings-'+command[0],dict(python=[sys.executable,'-S',SETTINGS/'settings.py',*command],
      rust=[RUST,'settings',*command]),args,lambda cmd:batch(cmd,env,15))


def telemetry(root,args):
  # Read-only desktop IPC. Never touch brightness hardware or contact a VPN.
  scripts=ROOT.parent/'scripts'
  linux=root/'dotfiles/linux'
  linux.mkdir(parents=True)
  (linux/'variables.env').touch()
  (linux/'scripts').symlink_to(ROOT.parents[2]/'scripts')
  executable(root/'ddcutil', '''case "$1" in
    detect) printf 'Display 1\\n I2C bus: /dev/i2c-3\\n' ;;
    --bus=3) test "$2" = getvcp && echo 'current value = 30, max value = 100' ;;
    *) exit 1 ;;
  esac''')
  executable(root/'nordvpn','echo "Status: Disconnected"')
  env=dict(os.environ,HOME=str(root),PATH=f'{root}:/usr/bin:/bin',
    XAUTHORITY=os.getenv('XAUTHORITY',str(Path.home()/'.Xauthority')),
    I3SOCK=subprocess.check_output(['i3','--get-socketpath'],text=True).strip())
  prefix=['timeout','--kill-after=1s','4s']
  for module,cmd in {
    'night-light':['systemctl','--user','show','gammastep','--property=LoadState,ActiveState'],
    'inhibitors':['systemd-inhibit','--list','--json=short'],
    'brightness':[scripts/'brightness','get'],
    'i3-mode':['i3-msg','-t','get_binding_state'],
    'i3-layout':['i3-msg','-t','get_tree'],
    'timezone-safety':[scripts/'timezone-suggestion.py','safe'],
    'describe-input':[sys.executable,'-S',SETTINGS/'settings.py','describe-input'],
    'system':None,
  }.items():
    def measure(native):
      if native:
        return batch([RUST,module] if module=='describe-input' else module,env,30)
      if cmd:
        return batch(prefix+cmd,env,30)
      status=batch(prefix+[scripts/'system-status'],env,30)
      sensors=batch(prefix+['sensors','-j'],env,30)
      return dict(cpu_ms=status['cpu_ms']+sensors['cpu_ms'])
    compare(module,dict(legacy=False,rust=True),args,measure)


def audio(root, args):
  # A private Pulse socket is mandatory even if the fixture daemons fail.
  pulse = root/'pulse/native'
  env = dict(HOME=str(root), XDG_RUNTIME_DIR=str(root), PIPEWIRE_RUNTIME_DIR=str(root),
             DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'],
             PULSE_SERVER='unix:'+str(pulse), PATH='/usr/bin:/bin',
             DBUS_SESSION_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
  legacy = ['timeout', '--kill-after=1s', '4s', 'sh', '-c',
    """printf '{"outputs":' && pactl -f json list sinks && printf ',"inputs":' &&
    pactl -f json list sources && printf ',"defaults":' && pactl -f json info && printf '}'"""]
  native = [AUDIO, 'audio-devices']
  def ready(sock, proc):
    end = time.monotonic()+5
    while not sock.is_socket():
      assert proc.poll() is None and time.monotonic()<end, 'fixture server failed'
      time.sleep(.02)
  with child(['pipewire'], env) as server:
    ready(root/'pipewire-0', server)
    with child(['pipewire-pulse'], env) as bridge:
      ready(pulse, bridge)
      subprocess.run(['pactl','load-module','module-null-sink','sink_name=fixture'],
                     check=True, env=env, timeout=4, stdout=subprocess.DEVNULL)
      def read(cmd):
        data = json.loads(subprocess.check_output(cmd, env=env, timeout=5))
        data['defaults'].pop('client_index', None)  # unique to each pactl connection
        return data
      reference = read(legacy)
      assert reference['outputs'] and reference['inputs']
      def panel(data):
        return dict(defaults=[data['defaults'][k] for k in ['default_sink_name','default_source_name']],
          devices=[(d['name'],d['description'],d.get('active_port'),d.get('ports'),
            [d['properties'].get(k) for k in ['device.class','media.class','node.nick','device.bus']])
            for group in ['outputs','inputs'] for d in data[group]])
      assert panel(read(native)) == panel(reference)
      mixer = [AUDIO,'audio-mixer']
      original = [sys.executable,ROOT.parent/'audio-mixer.py']
      snapshot=lambda cmd:json.loads(subprocess.check_output(cmd,env=env,timeout=5))
      state=snapshot(mixer)
      assert state == snapshot(original), state
      with child([AUDIO,'subscribe'],env) as watch:
        assert line(watch)=='devices'
        output=next(d for d in state['devices'] if d['kind']=='output')
        change=dict(kind='output',token=output['token'],operation='mute',value=True)
        updated=snapshot(mixer+[json.dumps(change)])
        assert next(d for d in updated['devices'] if d['kind']=='output')['muted']
        assert line(watch)=='devices'
        assert snapshot(original)==updated
        change.update(operation='channel',channel=output['channels'][0]['name'],value=45)
        updated=snapshot(mixer+[json.dumps(change)])
        assert snapshot(original)==updated
        change.update(token='stale')
        assert subprocess.run(mixer+[json.dumps(change)],env=env,timeout=5,capture_output=True).returncode!=0
      if args.runs and not os.getenv('QS_AUDIO_BEFORE'):
        compare('audio-subscribe',dict(legacy=['pactl','subscribe'],rust=[AUDIO,'subscribe']),
          args,lambda cmd:resident(cmd,env,args.seconds))
        compare('audio-devices', dict(legacy=legacy, rust=native), args, lambda cmd: batch(cmd,env,30))
        compare('audio-mixer', dict(legacy=original, rust=mixer), args, lambda cmd: batch(cmd,env,15))
      # WirePlumber's policy-only profile has no hardware monitors.
      with child(['wireplumber','-p','policy'],env) as policy:
        end=time.monotonic()+5
        while read(native)['defaults']['default_sink_name']!='fixture':
          assert policy.poll() is None and time.monotonic()<end
          time.sleep(.05)
        with child(['pacat','--playback','--device=fixture'],env) as stream:
          end=time.monotonic()+5
          while True:
            state=snapshot(mixer)
            if state['streams'] and state['streams'][0]['deviceIndex']==output['index']:
              break
            assert stream.poll() is None and time.monotonic()<end
            time.sleep(.05)
          assert snapshot(original)==state
          subprocess.run(['pactl','load-module','module-null-sink','sink_name=other'],
                         check=True, env=env, timeout=4, stdout=subprocess.DEVNULL)
          subprocess.run([AUDIO,'switch','sink','other'],env=env,check=True,timeout=5)
          end=time.monotonic()+4
          while True:
            state=snapshot(mixer)
            other=next(d for d in state['devices'] if d['name']=='other')
            if read(native)['defaults']['default_sink_name']=='other' and state['streams'][0]['deviceIndex']==other['index']:
              break
            assert time.monotonic()<end, state
            time.sleep(.05)
          if args.runs:
            if before := os.getenv('QS_AUDIO_BEFORE'):
              for i in range(int(os.getenv('QS_EXTRA_SINKS', '0'))):
                subprocess.run(['pactl','load-module','module-null-sink',f'sink_name=extra{i}'],
                               env=env,check=True,timeout=5,stdout=subprocess.DEVNULL)
              for op in [['switch','sink','other'], ['audio-devices'], ['audio-mixer']]:
                compare(op[0],dict(before=[before,*op], after=[AUDIO,*op]),args,
                        lambda cmd: batch(cmd,env,12))
            else:
              compare('audio-switch',dict(legacy=[ROOT.parent/'scripts/audio-switch','sink','other'],
                rust=[AUDIO,'switch','sink','other']),args,lambda cmd: batch(cmd,env,10))
          with child(['pacat','--record','--device=other.monitor'],env) as recording:
            end=time.monotonic()+5
            while True:
              state=snapshot(mixer)
              if len(state['streams'])==2 and state['streams'][1]['deviceIndex']==other['index']:
                break
              assert recording.poll() is None and time.monotonic()<end
              time.sleep(.05)
            assert state==snapshot(original)
            record=state['streams'][1]
            assert record['kind']=='recording'
            request=dict(kind='recording',token=record['token'],operation='mute',value=True)
            muted=snapshot(mixer+[json.dumps(request)])
            assert muted['streams'][1]['muted'] and muted==snapshot(original)
            # Monitor capture explicitly targets other.monitor. The policy-only
            # fixture does not reliably migrate it between monitor sources.
            subprocess.run([AUDIO,'switch','source','other.monitor'],env=env,check=True,timeout=5)
            assert subprocess.run([AUDIO,'switch','source','missing'],env=env,
                                  capture_output=True,timeout=5).returncode != 0
            assert snapshot(mixer)==muted


def session(root, args, addr):
  local = root/'dotfiles/linux/config/system-settings'
  local.mkdir(parents=True)
  (local.parent/'autorandr').symlink_to(SETTINGS.parent/'autorandr')
  shutil.copy(SETTINGS/'session-idle.py',local)
  for name in ['settings.py','schema.json','preferences.json']:
    shutil.copy(SETTINGS/name,local)
  store = root/'profiles.json'
  store.write_text('{"version":1,"automatic":true,"profiles":[]}')
  env = dict(HOME=str(root),XDG_CONFIG_HOME=str(root/'.config'),XDG_RUNTIME_DIR=str(root),XDG_SESSION_TYPE='x11',
    DOTFILES_MONITOR_PROFILES=str(store),DBUS_SESSION_BUS_ADDRESS=addr,DBUS_SYSTEM_BUS_ADDRESS=addr,
    PYTHONDONTWRITEBYTECODE='1',PATH=str(root)+':/usr/bin:/bin')
  for name, body in {
    'xset':'exit 0','xautolock':'exec sleep 300','xss-lock':'exec sleep 300','loginctl':'echo State=active\necho Type=x11',
    'autorandr':'exit 0','xrandr':'exit 0','hyprctl':'echo "[]"',
    'nordvpn':'echo "Status: Disconnected"', 'openeffectsctl':'echo "passthrough off (effects active)"',
    'headsetcontrol':"""echo '{"devices":[]}'""",
    'pactl':"""echo '{"sinks":[{"name":"fixture","index":1}],"sources":[],"cards":[],"source_outputs":[],"sink_inputs":[]}'""",
  }.items():
    executable(root/name,body)
  if not args.queries:
    compare('idle',dict(python=[sys.executable,local/'session-idle.py','run'],rust=[RUST,'session-idle']),
            args,lambda cmd: resident(cmd,dict(env,XDG_SESSION_ID='test'),args.seconds))
    compare('displays',dict(python=[sys.executable,SETTINGS/'monitors.py','watch'],rust=[RUST,'displays']),
            args,lambda cmd: resident(cmd,env,args.seconds))
  for module, cmd in {
    'vpn':['env','LC_ALL=C','timeout','-k','2s','10s','nordvpn','status'],
    'headset':['timeout','-k','1s','5s','headsetcontrol','-b','-o','json'],
    'power-profile':['timeout','-k','1s','4s',ROOT.parents[2]/'scripts/performance-profile','status'],
    'open-effects':['timeout','-k','1s','5s','openeffectsctl','passthrough'],
    'audio-mixer':[sys.executable,ROOT.parent/'audio-mixer.py'],
  }.items():
    native = [AUDIO,'audio-mixer'] if module=='audio-mixer' else module
    compare(module,dict(legacy=cmd,rust=native),args,lambda cmd: batch(cmd,env,30))
  if args.queries:
    return
  sock = root/'hypr/test/.socket2.sock'
  from hypr_socket import compositor, empty_desktop
  with compositor(root,empty_desktop,'test'), socket.socket(socket.AF_UNIX) as server:
    server.bind(str(sock))
    server.listen(args.runs)
    compare('page',dict(python=False,rust=True),args,
      lambda native: page(native,dict(env,XDG_SESSION_TYPE='wayland',HYPRLAND_INSTANCE_SIGNATURE='test')))


if __name__ == '__main__':
  parser=argparse.ArgumentParser()
  parser.add_argument('--runs',type=int,default=3)
  parser.add_argument('--seconds',type=int,default=11)
  parser.add_argument('--network',action='store_true')
  parser.add_argument('--queries',action='store_true')
  parser.add_argument('--audio',action='store_true')
  parser.add_argument('--telemetry',action='store_true')
  parser.add_argument('--settings',action='store_true')
  parser.add_argument('--power',action='store_true')
  parser.add_argument('--weather',action='store_true')
  parser.add_argument('--widgets',action='store_true')
  parser.add_argument('--startup',action='store_true')
  parser.add_argument('--locking',action='store_true')
  args=parser.parse_args()
  with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    from hypr_socket import compositor
    if args.locking:
      def fullscreen(request):
        assert request=='j/activewindow'
        if (root/'fullscreen').exists():
          (root/'checked').touch()
          return '{"fullscreen":2}'
        return '{"fullscreen":0}'
      with compositor(root,fullscreen), notifications(lambda *data: (root/'warning').write_text(data[3])) as address:
        locking(root,args,address)
    elif args.startup:
      startup(root,args)
    elif args.widgets:
      def widget(request):
        if request=='j/monitors':
          return '[{"focused":true,"name":"DP-1","height":1920,"width":1080}]' if (root/'fprintd-list').exists() else '[]'
        assert request=='j/devices'
        return '{"keyboards":[{"main":true,"active_keymap":"Example","capsLock":true,"numLock":true}]}'
      with compositor(root,widget):
        widgets(root,args)
    elif args.weather:
      weather(root,args)
    elif args.power:
      with notifications(lambda *data: None) as address:
        power(root,args,address)
    elif args.settings:
      with compositor(root,lambda req: 'ok' if req.startswith('/keyword input:') else 'error'):
        settings(root,args)
    elif args.telemetry:
      telemetry(root,args)
    elif args.audio:
      audio(root,args)
    elif args.network:
      env=isolate(root)
      compare('network',dict(python=[sys.executable,ROOT.parent.parent/'network-monitor/monitor.py'],
        rust=[RUST.with_name('network-monitor')]),args,lambda cmd: resident(cmd,env,args.seconds))
    else:
      addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
      desktop=Desktop(addr)
      try:
        session(root,args,addr)
      finally:
        desktop.close()
