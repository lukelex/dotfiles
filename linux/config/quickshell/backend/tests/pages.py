"""Compare on-demand settings pages without modifying a real session."""
import argparse
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile

from gi.repository import Gio, GLib
from benchmark import bluez, compare, RUST
from service_benchmark import SETTINGS, batch
from services import executable


def system_services(addr, run):
  bus, loop = bluez(addr)
  time = 'org.freedesktop.timedate1'
  locale = 'org.freedesktop.locale1'
  systemd = 'org.freedesktop.systemd1'
  calls = []
  timer = 'quickshell-updates.timer'
  states_by_name = {'a.service':'enabled', timer:'enabled-runtime'}
  def reply(conn, sender, path, interface, method, params, invocation):
    if method == 'ListTimezones':
      return invocation.return_value(GLib.Variant('(as)', (['UTC', 'Asia/Tokyo'],)))
    if method != 'ListUnitFilesByPatterns':
      calls.append(method)
      if method in ('Subscribe', 'Reload'):
        return invocation.return_value(None)
      if method in ('StartUnit', 'StopUnit'):
        assert params.unpack() == (timer, 'replace')
        job = path+'/job/42'
        conn.emit_signal(None, path, interface, 'JobRemoved', GLib.Variant('(uoss)', (42,job,timer,'done')))
        return invocation.return_value(GLib.Variant('(o)', (job,)))
      files, *flags = params.unpack()
      assert not any(flags)
      name = Path(files[0]).name
      if method == 'EnableUnitFiles':
        states_by_name[name] = 'enabled'
        return invocation.return_value(GLib.Variant('(ba(sss))', (True,[])))
      if method == 'DisableUnitFiles':
        states_by_name[name] = 'disabled'
      else:
        assert name == 'quickshell-updates.service'
      return invocation.return_value(GLib.Variant('(a(sss))', ([],)))
    states, patterns = params.unpack()
    if patterns == ['*.service'] and states == ['enabled','disabled']:
      rows = [('/usr/lib/systemd/user/z.service','disabled'),
              ('/etc/systemd/user/a.service',states_by_name['a.service']), ('skip@.service','enabled')]
    elif patterns == ['quickshell-updates.timer'] and states == []:
      rows = [('/etc/systemd/user/quickshell-updates.timer',states_by_name[timer])]
    else:
      rows = []
    invocation.return_value(GLib.Variant('(a(ss))', (rows,)))
  props = {'Timezone':('s','Asia/Tokyo'), 'CanNTP':('b',True), 'NTP':('b',False),
           'NTPSynchronized':('b',True), 'Locale':('as',['LC_TIME=C','LANG=ja_JP.UTF-8'])}
  def get(*args):
    return GLib.Variant(*props[args[-1]])
  try:
    for name, keys, method in [
      (time, ['Timezone','CanNTP','NTP','NTPSynchronized'],
       '<method name="ListTimezones"><arg type="as" direction="out"/></method>'),
      (locale, ['Locale'], ''),
      (systemd, [], '<method name="Subscribe"/><method name="Reload"/>'
                    '<method name="StartUnit"><arg type="s"/><arg type="s"/><arg type="o" direction="out"/></method>'
                    '<method name="StopUnit"><arg type="s"/><arg type="s"/><arg type="o" direction="out"/></method>'
                    '<method name="LinkUnitFiles"><arg type="as"/><arg type="b"/><arg type="b"/>'
                    '<arg type="a(sss)" direction="out"/></method>'
                    '<method name="EnableUnitFiles"><arg type="as"/><arg type="b"/><arg type="b"/>'
                    '<arg type="b" direction="out"/><arg type="a(sss)" direction="out"/></method>'
                    '<method name="DisableUnitFiles"><arg type="as"/><arg type="b"/>'
                    '<arg type="a(sss)" direction="out"/></method>'
                    '<method name="ListUnitFilesByPatterns"><arg type="as"/><arg type="as"/>'
                    '<arg type="a(ss)" direction="out"/></method>')]:
      owner = bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus',
                    'RequestName',GLib.Variant('(su)',(name,4)),None,0,3000,None)
      if owner.unpack() != (1,):
        raise RuntimeError('Run pages.py inside dbus-run-session')
      iface = name+'.Manager' if name == systemd else name
      body = ''.join(f'<property name="{key}" type="{props[key][0]}" access="read"/>' for key in keys)
      xml = f'<node><interface name="{iface}">{method}{body}</interface></node>'
      bus.register_object('/'+name.replace('.','/'), Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],
                          reply, get, None)
    assert run('date_time') == dict(zone='Asia/Tokyo', zones=['UTC','Asia/Tokyo'], ntp=False,
        synced=True, canNtp=True, locale='ja_JP.UTF-8', locales=['C','C.utf8'])
    assert [(s['key'],s['enabled']) for s in run('startup_apps')['services']] == [
      ('a.service',True), ('z.service',False)]
    assert run('updates')['scheduled'] is True
    assert not run('startup_apps','service',dict(key='a.service',enabled=False))['services'][0]['enabled']
    assert not run('updates','schedule',dict(enabled=False))['scheduled']
    assert run('updates','schedule',dict(enabled=True))['scheduled']
    assert calls == ['DisableUnitFiles','Reload',
                     'Subscribe','DisableUnitFiles','Reload','StopUnit',
                     'Subscribe','LinkUnitFiles','Reload','EnableUnitFiles','Reload','StartUnit'], calls
  finally:
    loop.quit()
    bus.close_sync(None)


def network(addr, run, folder):
  bus, loop = bluez(addr)
  nm = 'org.freedesktop.NetworkManager'
  root = '/org/freedesktop/NetworkManager'
  active = root+'/ActiveConnection/1'
  settings = root+'/Settings'
  def reply(conn, sender, path, interface, method, params, invocation):
    if method == 'ListConnections':
      return invocation.return_value(GLib.Variant('(ao)', ([settings+'/1',settings+'/2'],)))
    vpn = path.endswith('/2')
    identity = dict(uuid='work' if vpn else 'wired',id='Work' if vpn else 'Ethernet',
                    type='vpn' if vpn else '802-3-ethernet')
    values = {'connection': {k:GLib.Variant('s',v) for k,v in identity.items()},
              'ipv6':{'method':GLib.Variant('s','auto'),'dns':GLib.Variant('aay',[])}}
    invocation.return_value(GLib.Variant('(a{sa{sv}})',(values,)))
  def properties(conn,sender,path,interface,name):
    return {'ActiveConnections':GLib.Variant('ao',[active]),'Uuid':GLib.Variant('s','wired'),
      'Ip6Config':GLib.Variant('o',root+'/IP6Config/1'),'State':GLib.Variant('u',2),
      'Nameservers':GLib.Variant('aay',[bytes.fromhex('20010db8000000000000000000000001')])}[name]
  try:
    bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus',
      'RequestName',GLib.Variant('(su)',(nm,0)),None,0,3000,None)
    for path,iface,props,method in [
      (root,nm,{'ActiveConnections':'ao'},None),
      (active,nm+'.Connection.Active',{'Uuid':'s','State':'u','Ip6Config':'o'},None),
      (root+'/IP6Config/1',nm+'.IP6Config',{'Nameservers':'aay'},None),
      (settings,nm+'.Settings',{},('ListConnections','ao')),
      *[(settings+'/'+i,nm+'.Settings.Connection',{},('GetSettings','a{sa{sv}}')) for i in ['1','2']]]:
      body=''.join(f'<property name="{k}" type="{v}" access="read"/>' for k,v in props.items())
      if method:
        body+=f'<method name="{method[0]}"><arg type="{method[1]}" direction="out"/></method>'
      xml=f'<node><interface name="{iface}">{body}</interface></node>'
      bus.register_object(path,Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],reply,properties,None)
    rows=run('network_settings')['profiles']
    assert len(rows)==2 and rows[0]['dns']==['2001:db8::1'] and not rows[1]['active'],rows
    dns=dict(uuid='wired',previous=rows[0]['families'][0],servers='2001:db8::1, 2001:db8:0::1',ignore=True)
    log=folder/'nm.log'
    for change in [dict(previous={}),dict(uuid='missing'),*[dict(servers=s) for s in ['', '::', 'ff02::1', '127.0.0.1','invalid']]]:
      run('network_settings','dns',dict(dns,**change),fail=True)
    for uuid,activation in [('work','/old'),('wired',active)]:
      run('network_settings','vpn',dict(uuid=uuid,activation=activation),fail=True)
    assert not log.exists()
    run('network_settings','dns',dns)
    run('network_settings','vpn',dict(uuid='work',activation=''))
    assert log.read_text().splitlines()==['connection modify uuid wired ipv6.dns 2001:db8::1 ipv6.ignore-auto-dns yes',
                                         '--wait 35 connection up uuid work']
  finally:
    loop.quit()
    bus.close_sync(None)


def exercise(base, args):
  addr=os.environ['DBUS_SESSION_BUS_ADDRESS']
  native=Path(os.getenv('QS_TEST_DESKTOP',RUST.with_name('qs-desktop')))
  for name,body in {
    'systemctl':'''case "$2" in
      list-unit-files) echo "example.service $(cat "$HOME/unit") enabled"; echo "example@.service disabled disabled";;
      enable|disable) if [ "$3" = -- ]; then echo "$2"d > "$HOME/unit"; else echo "$2"d > "$HOME/timer"; fi ;;
      is-enabled) cat "$HOME/timer";;
      link) exit 0;;
      *) exit 1;;
    esac''',
    'timedatectl':'''case "$1" in
      list-timezones) printf 'UTC\\nEurope/Berlin\\n';;
      show) printf 'Timezone=UTC\\nCanNTP=yes\\nNTP=yes\\nNTPSynchronized=no\\n';;
      *) echo "$*" >> "$HOME/clock";;
    esac''',
    'localectl':'''if [ "$1" = status ]; then echo 'System Locale: LANG=C.utf8'; else echo "$*" >> "$HOME/clock"; fi''',
    'locale':"printf 'C\\nC.utf8\\n'", 'pacman':"echo 'linux 6.12'",'fc-list':'echo Example',
    'checkupdates':'echo check >> "$HOME/check"; exit 2',
    'yay':'''test ! -f "$HOME/offline" || exit 1; echo "example 1 -> 2"''',
    'u_theme':'echo dark','nmcli':'echo "$*" >> "$HOME/nm.log"',
    'xwallpaper':'exit 0','xrandr':'exit 1','awww':'exit 0',
  }.items():
    executable(base/name,body)
  for label in ['legacy','rust']:
    folder=base/label
    folder.mkdir()
    for name in ['unit','timer']:
      (folder/name).write_text('disabled\n')
    data=folder/'share'
    (data/'applications').mkdir(parents=True)
    (data/'applications/test.desktop').write_text('[Desktop Entry]\nType=Application\nName=Sample\nExec=/bin/true\nMimeType=text/plain;\n')
    (data/'icons/Example').mkdir(parents=True)
    (data/'icons/Example/index.theme').touch()
    env=dict(PATH=f'{base}:/usr/bin:/bin',HOME=str(folder),XDG_CONFIG_HOME=str(folder),XDG_DATA_HOME=str(data),
             XDG_SESSION_TYPE='x11',DBUS_SYSTEM_BUS_ADDRESS=addr,DBUS_SESSION_BUS_ADDRESS='unix:path='+str(folder/'absent'),
             GSETTINGS_BACKEND='memory',DOTFILES_PREFERENCES=str(folder/'preferences.json'))
    shutil.copy(SETTINGS/'preferences.json',folder)
    def cmd(page,action):
      return [native,page,action] if label=='rust' else [sys.executable,'-B',SETTINGS/(page+'.py'),action]
    def run(page,action='read',payload=None,fail=False):
      out=subprocess.run(cmd(page,action),input=json.dumps(payload or {})+'\n',text=True,capture_output=True,env=env,timeout=8)
      assert (out.returncode!=0)==fail,(page,action,out.stderr)
      if not fail:
        return json.loads(out.stdout)
    current={name:run(name) for name in ['date_time','startup_apps','updates','user_environment','appearance','default_apps','network_settings']}
    if label=='legacy':
      reference=current
    else:
      for name,expected in reference.items():
        assert expected==current[name],(name,[key for key in expected if current[name].get(key)!=expected[key]])
    assert not (folder/'check').exists()
    assert run('updates','check')['updates']['packages']==[]
    assert run('updates','aur')['aur']['packages']==['example 1 -> 2']
    (folder/'offline').touch()
    run('updates','aur',fail=True)
    assert run('updates')['aur']['packages']==['example 1 -> 2']
    for enabled in [True,False]:
      assert run('updates','schedule',dict(enabled=enabled))['scheduled']==enabled
    for action,value in [('zone','Unknown'),('ntp','false'),('locale','LANG=C')]:
      run('date_time',action,dict(value=value),fail=True)
    assert not (folder/'clock').exists()
    status=run('date_time','ntp',dict(value=True))
    assert status['ntp'] and not status['synced'] and status['locale']=='C.utf8'
    for action,key in [('app','../other'),('service','example@.service'),('service','missing.service')]:
      run('startup_apps',action,dict(key=key,enabled=True),fail=True)
    assert run('startup_apps','service',dict(key='example.service',enabled=True))['services'][0]['enabled']
    for enabled in [False,True]:
      rows=run('startup_apps','app',dict(key='dropbox',enabled=enabled))['apps']
      assert next(r for r in rows if r['key']=='dropbox')['enabled']==enabled
    request=dict(name='EDITOR',value='my editor',previous=None,shared=True)
    run('user_environment','save',request)
    for change in [dict(name='HOME'),dict(name='API_KEY'),dict(value='new'),dict(value='$HOME',previous='my editor',wasShared=True)]:
      run('user_environment','save',dict(request,**change),fail=True)
    assert (folder/'environment.d/90-quickshell.conf').read_text()=='# Desktop and interactive shells\nEDITOR="my editor"\n'
    target=folder/'linked'
    target.write_text('[Default Applications]\ntext/plain=old.desktop\n[Added Associations]\ntext/plain=other.desktop;\n')
    link=folder/'mimeapps.list'
    link.symlink_to(target)
    run('default_apps','set',dict(role='Text editor',app='test.desktop'))
    assert link.is_symlink() and target.read_text().endswith('text/plain=test.desktop;\n[Added Associations]\ntext/plain=other.desktop;\n')
    run('default_apps','set',dict(role='Text editor',app='not-installed.desktop'),fail=True)
    if current['appearance']['choices']:
      run('appearance','set',dict(key='font-name',value='Example 11'))
      run('appearance','set',dict(key='icon-theme',value='Example'))
      for v in [5,6]:
        qt=(folder/f'qt{v}ct/qt{v}ct.conf').read_text()
        assert 'Example,11' in qt and 'icon_theme=Example' in qt
    state=current['network_settings']['proxy']
    if state:
      endpoints={k:dict(host='',port='') for k in ['http','https','ftp','socks']}
      endpoints['https']=dict(host='proxy.example',port='8443')
      proxy=dict(mode='manual',previous=state,endpoints=endpoints,bypass='localhost, ::1')
      assert run('network_settings','proxy',proxy)['proxy']['mode']=='manual'
      for url in ['file:///config','https://user:pass@example.org','https://example.org:99999']:
        run('network_settings','proxy',dict(proxy,mode='auto',url=url),fail=True)
      for host,port in [('user:pass@example.org',80),('proxy',65536),('proxy',0)]:
        endpoints['ftp']=dict(host=host,port=port)
        run('network_settings','proxy',proxy,fail=True)
    if label=='rust':
      scheme=folder/'.local/state/dotfiles/color-scheme'
      scheme.parent.mkdir(parents=True,exist_ok=True)
      scheme.write_text('light\n')
      assert run('appearance')['mode']=='light'
      scheme.write_text('invalid\n')
      assert run('appearance')['mode']=='dark'
      network(addr,run,folder)
      env['DBUS_SESSION_BUS_ADDRESS']=addr
      system_services(addr,run)
    if args.runs and label=='rust':
      for page in current:
        compare(page,dict(legacy=[sys.executable,'-B',SETTINGS/(page+'.py'),'read'],rust=cmd(page,'read')),
          args,lambda invocation:batch(invocation,env,6,b'{}\n'))
      picture=folder/'image.png'
      picture.write_bytes(b'image fixture')
      compare('wallpaper',dict(legacy=[sys.executable,SETTINGS/'wallpaper.py','choose',picture],
        rust=[RUST,'wallpaper','choose',picture]),args,lambda invocation:batch(invocation,env,10))


if __name__=='__main__':
  parser=argparse.ArgumentParser()
  parser.add_argument('--runs',type=int,default=0)
  with tempfile.TemporaryDirectory() as tmp:
    exercise(Path(tmp),parser.parse_args())
