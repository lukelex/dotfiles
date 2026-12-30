"""Private buses and PATH: no real suspend, camera, desktop actions or network."""
from contextlib import ExitStack
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

from gi.repository import Gio, GLib
from notifications import notifications
from services import bluez, child, executable, line


def signals(binary, root, env):
  bus, loop = bluez(env['DBUS_SYSTEM_BUS_ADDRESS'])
  if bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                   'NameHasOwner', GLib.Variant('(s)', ('org.freedesktop.systemd1',)),
                   None, 0, 3000, None).unpack()[0]:
    raise RuntimeError('Run helpers.py inside dbus-run-session')
  power = 'org.freedesktop.UPower'
  battery = '/org/freedesktop/UPower/devices/battery_BAT0'
  device = '/org/bluez/hci0/dev_11_22_33_44_55_66'
  bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                'RequestName', GLib.Variant('(su)', (power, 0)), None, 0, 3000, None)
  sample = dict(State=('u', 1), Type=('u', 2), PowerSupply=('b', True),
                Model=('s', 'pack'), Serial=('s', 'first'), ChargeThresholdSupported=('b', True),
                ChargeThresholdEnabled=('b', False), ChargeEndThreshold=('u', 80),
                IsPresent=('b', True), Percentage=('d', 3.0),
                TimeToEmpty=('x', 0), TimeToFull=('x', 5400))
  queried = threading.Event()

  def changed(path, interface, key, kind, value):
    bus.emit_signal(None, path, 'org.freedesktop.DBus.Properties', 'PropertiesChanged',
                    GLib.Variant('(sa{sv}as)', (interface, {key: GLib.Variant(kind, value)}, [])))

  def register(path, interface, xml, callback=None, props=None):
    node = f'<node><interface name="{interface}">{xml}</interface></node>'
    bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(node).interfaces[0], callback, props, None)

  def enumerate_devices(*args):
    args[-1].return_value(GLib.Variant('(ao)', ([battery],)))

  def read(*args):
    key = args[-1]
    value = GLib.Variant(*sample[key])
    if key == 'Percentage':
      queried.set()
    return value

  register('/org/freedesktop/UPower', power,
           '<method name="EnumerateDevices"><arg type="ao" direction="out"/></method>', enumerate_devices)
  writes = []
  def enable(conn, sender, path, interface, method, params, invocation):
    limited, = params.unpack()
    writes.append(limited)
    sample['ChargeThresholdEnabled'] = ('b', limited)
    invocation.return_value(None)

  register(battery, power+'.Device', '<method name="EnableChargeThreshold"><arg type="b"/></method>'
           + ''.join(f'<property name="{k}" type="{t}" access="read"/>'
           for k, (t, _) in sample.items()), enable, read)

  def panel(*args):
    return json.loads(subprocess.check_output([binary, 'battery', 'panel', *args], env=env, timeout=5))

  initial = panel()
  assert initial['limit'] == 80 and initial['limited'] is False
  request = json.dumps(dict(device=initial['device'], limited=True))
  sample['Serial'] = ('s', 'replacement')
  assert panel(request)['device'] != initial['device'] and not writes
  sample['Serial'] = ('s', 'first')
  assert panel(request)['limited'] is True and writes == [True]
  register(device, 'org.bluez.Device1', '<property name="Alias" type="s" access="read"/>'
           '<property name="Icon" type="s" access="read"/>',
           props=lambda *args: GLib.Variant('s', 'Test' if args[-1] == 'Alias' else 'input-mouse'))
  calls = []
  nm = 'org.freedesktop.NetworkManager'
  for name in ['in.co.funinkina.Daemon', 'org.freedesktop.Notifications', 'org.mpris.MediaPlayer2.playerctld', nm]:
    bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                  'RequestName', GLib.Variant('(su)', (name, 0)), None, 0, 3000, None)

  def call(conn, sender, path, interface, method, params, invocation):
    calls.append((method, params.unpack()))
    if method == 'Notify':
      if params.unpack()[0] == 'Bluetooth connections':
        with (root/'sent').open('a') as log:
          print(params.unpack()[6]['wired-tag'], *params.unpack()[3:5], file=log)
      invocation.return_value(GLib.Variant('(u)', (37,)))
      bus.emit_signal(None, path, interface, 'ActionInvoked', GLib.Variant('(us)', (37, 'turn-on')))
    else:
      invocation.return_value(None)

  register('/in/co/funinkina/Daemon', 'in.co.funinkina.Effects1',
           '<method name="SetBypass"><arg type="b"/></method>', call)
  register('/org/mpris/MediaPlayer2', 'org.mpris.MediaPlayer2.Player', '<method name="PlayPause"/>', call)
  register('/org/freedesktop/Notifications', 'org.freedesktop.Notifications',
           '<method name="Notify">' + ''.join(f'<arg type="{k}"/>' for k in ['s','u','s','s','s','as','a{sv}','i']) +
           '<arg type="u" direction="out"/></method><method name="CloseNotification"><arg type="u"/></method>', call)
  clients = []
  def lookup(conn, sender, path, interface, method, params, invocation):
    clients.append(sender)
    invocation.return_value(GLib.Variant('(o)', ('/test/device',)))
  register('/org/freedesktop/NetworkManager', nm, '<method name="GetDeviceByIpIface">'
           '<arg type="s"/><arg type="o" direction="out"/></method>', lookup)
  register('/test/device',nm+'.Device','<property name="Ip4Config" type="o" access="read"/>'
           '<property name="Ip6Config" type="o" access="read"/>',
           props=lambda *a: GLib.Variant('o','/test/'+a[-1]))
  register('/test/device', nm+'.Device.Wireless',
           '<property name="ActiveAccessPoint" type="o" access="read"/>',
           props=lambda *a: GLib.Variant('o', '/test/ap'))
  register('/test/ap', nm+'.AccessPoint', '<property name="Frequency" type="u" access="read"/>',
           props=lambda *a: GLib.Variant('u', 5180))

  def ip_property(conn,sender,path,iface,key):
    if key=='Gateway':
      return GLib.Variant('s','192.0.2.1' if 'IP4' in iface else '')
    if key=='Nameservers':
      return GLib.Variant('aay',[socket.inet_pton(socket.AF_INET6,'2001:db8::ff')])
    if key=='NameserverData':
      return GLib.Variant('aa{sv}',[dict(address=GLib.Variant('s','192.0.2.2'))])
    ip,prefix=('192.0.2.3',24) if 'IP4' in iface else ('2001:db8::2',64)
    return GLib.Variant('aa{sv}',[dict(address=GLib.Variant('s',ip),prefix=GLib.Variant('u',prefix))])

  for family, dns, kind in [(4,'NameserverData','aa{sv}'),(6,'Nameservers','aay')]:
    register(f'/test/Ip{family}Config', f'{nm}.IP{family}Config',
             '<property name="AddressData" type="aa{sv}" access="read"/>'
             '<property name="Gateway" type="s" access="read"/>'
             f'<property name="{dns}" type="{kind}" access="read"/>', props=ip_property)
  try:
    def run(*args):
      subprocess.run([binary, 'helper', *args], env=env, check=True, timeout=5)
    run('open-effects', '--on')
    run('music', 'toggle')
    assert calls == [('SetBypass', (True,)), ('PlayPause', ())]
    executable(root/'iw','exit 1')
    executable(root/'nmcli','exit 1')
    data=subprocess.check_output([binary,'helper','wifi','wlan0'],env=env,timeout=4)
    assert json.loads(data)==['IPv4 address: 192.0.2.3/24','IPv4 gateway: 192.0.2.1',
                              'IPv4 DNS: 192.0.2.2','IPv6 address: 2001:db8::2/64',
                              'IPv6 DNS: 2001:db8::ff', 'Frequency: 5180 MHz'],data
    # Independent detail panels reuse one connection, but read the device
    # again each time. The standalone CLI has its own connection.
    with child([binary, 'serve'], env) as proc:
      assert json.loads(line(proc))['event'] == 'ready'
      for generation in [1, 2]:
        for op in ['start', 'request', 'stop']:
          request = dict(module='wifi', generation=generation, op=op, data=dict(id=1, adapter='wlan0'))
          proc.stdin.write((json.dumps(request) + '\n').encode())
          if op == 'request':
            assert json.loads(line(proc))['data']['rows'] == json.loads(data)
          if op == 'stop':
            assert json.loads(line(proc))['event'] == 'stopped'
    assert len(clients) == 3 and clients[0] != clients[1] == clients[2]
    executable(root/'systemctl', 'if [ "$2" = show ]; then echo inactive; else echo "$*" >> "$HOME/service"; fi')
    executable(root/'gammastep', 'exit 0')
    executable(root/'pidof', 'exit 1')
    weather = root/'.cache/weather'
    weather.mkdir(parents=True)
    now = int(time.time())
    def cache(rise, sunset):
      (weather/'current.json').write_text(json.dumps(dict(sys=dict(sunrise=rise,sunset=sunset))))
    cache(now-7200, now-3600)
    run('night-mode-sunset')
    assert calls[-1][0] == 'Notify' and (root/'service').read_text() == '--user start gammastep\n'
    run('night-mode-sunset')
    assert len(calls) == 3
    (root/'night-mode-sunset-notification-id').write_text('42\n')
    run('nightmode', 'off')
    assert calls[-1] == ('CloseNotification', (42,))
    cache(now+3600, now+40000)
    run('night-mode-sunset')
    assert len(calls) == 4
    executable(root/'upower', '''if [ "$1" = -e ]; then echo /battery/BAT0; else
      printf 'state: charging\\npercentage: 3%%\\ntime to full: 1.5 hours\\n'; fi
      touch "$HOME/used-cli"''')
    def widget(name):
      return subprocess.check_output([binary,'session-lock',name],env=env,text=True,timeout=4).strip()
    assert widget('battery').endswith('3% · full in 1.5 hours')
    assert '3%' in Path(widget('battery-ring')).read_text()
    assert not (root/'used-cli').exists()
    sample['State']=('u',2)
    sample['TimeToFull']=('x',0)
    sample['TimeToEmpty']=('x',1500)
    assert widget('battery').endswith('3% · 25.0 minutes left')
    sample['State']=('u',1)
    queried.clear()
    with child([binary, 'helper', 'battery-policy'], env) as proc:
      assert queried.wait(3) and proc.poll() is None
      queried.clear()
      for value in range(10):
        changed('/org/freedesktop/UPower/devices/mouse_test', power+'.Device',
                'Percentage', 'd', float(value))
      assert not queried.wait(.2) and proc.poll() is None
      bus.emit_signal(None, '/org/freedesktop/UPower', power, 'DeviceAdded',
                      GLib.Variant('(o)', (battery,)))
      assert queried.wait(3)
      for key, value in [('Percentage', 5.1), ('State', 2), ('IsPresent', False),
                         ('Percentage', 5.0), ('IsPresent', True)]:
        queried.clear()
        kind = sample[key][0]
        sample[key] = (kind, value)
        changed(battery, power+'.Device', key, kind, value)
        assert queried.wait(3), (key, proc.poll())
      assert proc.wait(3) == 0 and (root/'exit').read_text() == 'suspend\n'
    with child([binary, 'helper', 'bluetooth-notify'], env) as proc:
      for _ in range(50):
        changed(device, 'org.bluez.Device1', 'Trusted', 'b', True)
        changed(device, 'org.bluez.Device1', 'Connected', 'b', False)
        time.sleep(.03)
        if (root/'sent').exists():
          break
      lines = (root/'sent').read_text().splitlines()
      assert proc.poll() is None and lines
      assert all('bluetooth-11-22-33-44-55-66' in s and 'disconnected Mouse: Test' in s for s in lines), lines
  finally:
    loop.quit()
    bus.close_sync(None)


def workspace(binary, root, env):
  path = str(root/'i3')
  (root/'sent').unlink(missing_ok=True)
  with socket.socket(socket.AF_UNIX) as server:
    server.bind(path)
    server.listen()
    server.settimeout(4)
    with child([binary, 'helper', 'i3-workspaces'], dict(env, I3SOCK=path)) as proc:
      conn, _ = server.accept()
      with conn:
        conn.settimeout(3)
        magic, length, kind = struct.unpack('=6sII', conn.recv(14, socket.MSG_WAITALL))
        assert magic == b'i3-ipc' and kind == 2
        assert json.loads(conn.recv(length, socket.MSG_WAITALL)) == ['workspace']
        for kind, payload in [(2, {'success': True}), (1 << 31, {'change': 'init'}),
                              (1 << 31, {'change': 'focus', 'current': {'name': '1', 'output': 'DP-1'}})]:
          data = json.dumps(payload).encode()
          conn.sendall(struct.pack('=6sII', magic, len(data), kind) + data)
        for _ in range(50):
          if (root/'sent').exists():
            break
          time.sleep(.02)
        assert (root/'sent').read_text().endswith('"1" on "DP-1"\n')
        proc.terminate()
        proc.wait(3)
    def reply(kind, command, value):
      conn,_=server.accept()
      with conn:
        conn.settimeout(2)
        magic,length,request=struct.unpack('=6sII',conn.recv(14,socket.MSG_WAITALL))
        assert request==kind and conn.recv(length,socket.MSG_WAITALL).decode()==command
        data=json.dumps(value).encode()
        conn.sendall(struct.pack('=6sII',magic,len(data),kind)+data)
    success=[dict(success=True)]
    with child([binary,'helper','i3-scratchpad-toggle'],dict(env,I3SOCK=path)) as proc:
      reply(4,'',{})
      reply(0,'scratchpad show',success)
      reply(4,'',dict(floating_nodes=[dict(scratchpad_state='changed',nodes=[
            dict(id=22,focused=True,marks=['__dotfiles_scratch_fullscreen_22'])])]))
      reply(0,'[con_id=22] fullscreen enable',success)
      assert proc.wait(2)==0
    with child([binary,'helper','focus','class','test.app'],dict(env,I3SOCK=path)) as proc:
      reply(0,r'[class="^(?i)test\.app$"] focus',success)
      assert proc.wait(2)==0


def main(binary, desktop):
  from hypr_socket import compositor
  def respond(request):
    if request.startswith('j/'):
      if replies[request] is None:
        (root/'picker.ready').touch()
      return replies[request]
    with (root/'hypr-actions').open('a') as log:
      print(request, file=log)
    return 'ok'
  replies = {
    'j/getoption general:layout': '{"str":"master"}',
    'j/activewindow': '{"mapped":true,"at":[10,20],"size":[300,400],"workspace":{"id":1},"floating":false}',
    'j/clients': '[{"workspace":{"id":1},"floating":true,"address":"0x1","focusHistoryID":1}]',
    'j/monitors': '[{"focused":true,"name":"DP-1"}]',
  }
  with tempfile.TemporaryDirectory() as tmp, compositor(tmp,respond), ExitStack() as stack:
    root = Path(tmp)
    addr = os.environ['DBUS_SESSION_BUS_ADDRESS']
    env = dict(HOME=tmp, PATH=tmp+':/usr/bin', XDG_RUNTIME_DIR=tmp, DBUS_SYSTEM_BUS_ADDRESS=addr,
               DBUS_SESSION_BUS_ADDRESS=addr, CAMERA=str(root/'no-camera'), GSETTINGS_BACKEND='memory')
    executable(root/'u_exit', 'echo "$*" >> "$HOME/exit"')
    executable(root/'notify-send', 'exit 99')
    signals(binary, root, env)
    calls = []
    def record(app, replaces, icon, title, body, actions, hints, expiry):
      calls.append((app, replaces, icon, title, body, actions, hints, expiry))
      with (root/'sent').open('a') as log:
        print(*(f'{k}:{v}' for k,v in hints.items()), title, *([body] if body else []), file=log)
    env['DBUS_SESSION_BUS_ADDRESS'] = stack.enter_context(notifications(record))
    workspace(binary, root, env)
    assert calls[-1][6:] == ({'wired-tag':'system','urgency':1},650)

    def run(*args):
      return subprocess.check_output([binary, 'helper', *args], env=env, timeout=5, text=True).strip()
    def prompt(title):
      return run('notify', 'Wi-Fi', 'wifi', 'normal', '15000', '1', title, 'body',
                 'switch', 'Switch', 'stay', 'Stay')
    assert prompt('Choose') == 'stay'
    assert calls[-1] == ('Wi-Fi', 0, 'wifi', 'Choose', 'body',
                         ['switch', 'Switch', 'stay', 'Stay'], {'urgency':1}, 15000)
    assert prompt('Dismiss') == ''
    start = time.monotonic()
    try:
      prompt('Timeout')
      raise AssertionError('Expected notification timeout')
    except subprocess.CalledProcessError:
      assert .8 < time.monotonic() - start < 3
    with socket.socket(socket.AF_UNIX) as stalled:
      stalled.bind(str(root/'stalled'))
      stalled.listen()
      result = subprocess.run([binary, 'helper', 'notify', 'Test', '', 'normal', '0', '1', 'Title', ''],
                              env=dict(env, DBUS_SESSION_BUS_ADDRESS='unix:path='+str(root/'stalled')),
                              timeout=3, capture_output=True)
      assert result.returncode and b'TimedOut' in result.stderr, result
    try:
      run('autobright', 'start')
      pid = (root/'.cache/autobright/pid').read_text()
      run('autobright', 'start')
      assert (root/'.cache/autobright/pid').read_text() == pid and run('autobright', 'get') == 'true'
    finally:
      run('autobright', 'stop')
    assert run('autobright', 'get') == 'false'
    executable(root/'ddcutil', '''case "$*" in
      detect) printf 'Display 1\\n I2C bus: /dev/i2c-4\\nInvalid display\\n I2C bus: /dev/i2c-7\\n';;
      "--bus=4 getvcp 10") echo "current value = 99, max value = 100";;
      *) echo "$*" >> "$HOME/ddc";;
    esac''')
    assert run('monitors', 'brightness', 'list') == '/dev/i2c-4'
    run('monitors', 'brightness', 'inc')
    assert (root/'ddc').read_text() == '--bus=4 setvcp 10 100\n'
    executable(root/'kvantummanager', 'echo "$*" > "$HOME/kv"')
    config = root/'.config'
    (config/'system-settings').mkdir(parents=True)
    (config/'system-settings/appearance.conf').write_text('icon-theme=Custom\n')
    for action, theme in [('init', 'dark'), ('toggle', 'light')]:
      subprocess.run([desktop, 'theme', action], env=env, check=True, timeout=4)
      assert (root/'.local/state/dotfiles/color-scheme').read_text().strip() == theme
      settings = (config/'gtk-4.0/settings.ini').read_text()
      assert 'gtk-icon-theme-name=Custom' in settings and 'Colloid-Teal-'+theme.title() in settings
    assert calls[-1][6:] == ({'wired-tag':'theme', 'urgency':0}, 3000)
    executable(root/'gh', '''case "$4" in
      /notifications*) echo '[{"subject":{"type":"PullRequest","url":"https://api.github.com/repos/a/b/pulls/2"}}]';;
      */reviews*) cat "$HOME/replies";;
      /repos/a/b/pulls/2) echo '{"title":"Example","state":"open","draft":true}';;
      *) exit 1;;
    esac''')
    reviews = [dict(id=77,submitted_at='yesterday',state='COMMENTED',user=dict(login='tester'))]
    (root/'replies').write_text(json.dumps(reviews))
    (root/'sent').unlink(missing_ok=True)
    run('github-review-notify')
    assert not (root/'sent').exists()
    reviews.append(dict(reviews[0], id=78))
    (root/'replies').write_text(json.dumps(reviews))
    run('github-review-notify')
    run('github-review-notify')
    lines = (root/'sent').read_text().splitlines()
    assert len(lines)==1 and 'https://github.com/a/b/pull/2' in lines[0] and 'status:draft' in lines[0]
    executable(root/'iw','touch "$HOME/iw-called"; exit 1')
    executable(root/'nmcli','printf "IP4.ADDRESS[1]:192.0.2.1/24\\nIP6.DNS[1]:2001:db8::ff\\n"')
    assert json.loads(run('wifi','wlan0')) == ['IPv4 address: 192.0.2.1/24','IPv6 DNS: 2001:db8::ff']
    assert not (root/'iw-called').exists()
    icon=root/'.local/share/icons/hicolor/32x32/apps/test-helper.png'
    icon.parent.mkdir(parents=True)
    icon.touch()
    assert run('icon','test-helper') == str(icon)
    executable(root/'nordvpn','echo "$LC_ALL:$*"')
    assert run('vpn','connect','United_Kingdom')=='C:connect United_Kingdom'
    for name in ['xset','xautolock','qs']:
      executable(root/name,'echo "$*" >> "$HOME/x11"')
    run('keep-awake','off','1200')
    assert (root/'x11').read_text().splitlines()==['-enable','s on +dpms','dpms 1200 0 0']
    env['HYPRLAND_INSTANCE_SIGNATURE']='fixture'
    run('hypr-cycle-layout')
    run('hypr-focus-mode-toggle')
    marker = root/'qs-lock-osd'/'wayland'
    marker.parent.mkdir(exist_ok=True)
    marker.write_text('{}')
    run('hypr-dpms','off')
    assert json.loads(marker.read_text()) == {}
    run('hypr-dpms','on')
    assert json.loads(marker.read_text()) == {'wake': True}
    marker.unlink()
    assert (root/'hypr-actions').read_text().splitlines()==[
      '/keyword general:layout monocle','/dispatch focuswindow address:0x1',
      '/dispatch hl.dsp.dpms(false)','/dispatch hl.dsp.dpms(true)']
    executable(root/'wl-copy','if [ $# = 0 ]; then cat > "$HOME/path-copied"; fi')
    for name in ['play','satty']:
      executable(root/name,'exit 1')
    executable(root/'slurp','echo "1,2 30x40"')
    executable(root/'grim','echo "$1 $2" > "$3"')
    for mode in ['region','window','output']:
      run('screenshot',mode)
    assert (root/'path-copied').read_text() == calls[-1][4]
    assert calls[-1][5:] == (['copy','Copy path'], {'urgency':1}, 10000)
    images = root/'screenshots'
    assert sorted(p.read_text().strip() for p in images.iterdir()) == ['-g 1,2 30x40','-g 10,20 300x400','-o DP-1']
    executable(root/'satty','echo edited > "$4"')
    run('screenshot')
    assert sum(p.read_text()=='edited\n' for p in images.iterdir())==1
    executable(root/'fuzzel','if [ "$2" = --dmenu ]; then cat >/dev/null; echo Graphite; else echo "$1"; fi')
    assert run('fuzzel','--theme').endswith('/graphite.ini')
    assert run('fuzzel').endswith('/graphite.ini')
    executable(root/'qs','echo "$@" > "$HOME/qs-args"; echo ok')
    run('settings','search','two','words')
    assert (root/'qs-args').read_text().endswith('settings search two words\n')
    executable(root/'hyprland-share-picker','echo "fallback $*"')
    env['XDPH_WINDOW_SHARING_LIST']='123[HC>]app[HT>]test[HE>]456[HA>]'
    replies['j/clients']='invalid'
    assert run('share-picker') == 'fallback --allow-token'
    launcher = root/'u_hypr-share-picker.py'
    launcher.symlink_to(Path(binary).resolve())
    assert subprocess.check_output([launcher, '--picker'], env=env, timeout=5).strip() == b'fallback --allow-token'
    replies['j/clients']=None
    with child([binary,'helper','share-picker'],env) as supervisor:
      for _ in range(100):
        if (root/'picker.ready').exists():
          break
        time.sleep(.02)
      assert (root/'picker.ready').exists()
      supervisor.terminate()
      assert supervisor.wait(2)==0 and not supervisor.stdout.read()


if __name__ == '__main__':
  if sys.argv[1] != '--private':
    os.execvp('dbus-run-session', ['dbus-run-session', '--', sys.executable, '-B', __file__, '--private', *sys.argv[1:]])
  main(*sys.argv[2:])
