"""Compare XI2 events on Xvfb's virtual mouse, never on the session display."""
from contextlib import ExitStack
import json
import os
import select
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def stop(process):
  if process.poll() is None:
    process.kill()
  process.wait(timeout=3)


with ExitStack() as stack:
  server = subprocess.Popen(['Xvfb', '-displayfd', '1', '-nolisten', 'tcp', '-noreset'],
                            stdout=subprocess.PIPE)
  stack.callback(stop, server)
  assert select.select([server.stdout], [], [], 5)[0]
  number = server.stdout.readline().strip().decode()
  assert number.isdigit() and server.poll() is None
  env = dict(os.environ, DISPLAY=':' + number, XDG_SESSION_TYPE='x11')

  def xinput(*args):
    assert server.poll() is None
    return subprocess.check_output(['xinput', *args], env=env, timeout=3)

  assert b'Xvfb mouse' in xinput('list', '--short')
  watchers = []
  for command in ([sys.executable, '-S', '../../system-settings/x11_input.py'],
                  [sys.argv[1], 'x11-input']):
    watcher = subprocess.Popen(command, env=env, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, bufsize=0)
    stack.callback(stop, watcher)
    watchers.append(watcher)

  def changed(watcher):
    assert select.select([watcher.stdout], [], [], 3)[0], 'missing pointer event'
    assert watcher.stdout.readline() == b'changed\n'

  # Wait for both subscriptions by toggling the virtual mouse. A watcher
  # can subscribe between the two requests, so drain startup events first.
  ready = set()
  for _ in range(20):
    xinput('disable', 'Xvfb mouse')
    xinput('enable', 'Xvfb mouse')
    for pipe in select.select([w.stdout for w in watchers if w.stdout not in ready], [], [], 0.1)[0]:
      assert pipe.readline() == b'changed\n'
      ready.add(pipe)
    if len(ready) == 2:
      break
  assert len(ready) == 2
  for w in watchers:
    while select.select([w.stdout], [], [], 0.1)[0]:
      changed(w)

  xinput('disable', 'Xvfb keyboard')
  xinput('enable', 'Xvfb keyboard')
  assert not select.select([w.stdout for w in watchers], [], [], 0.2)[0]
  for action in ('disable', 'enable'):
    xinput(action, 'Xvfb mouse')
    for w in watchers:
      changed(w)
  xinput('create-master', 'fixture')
  for w in watchers:
    changed(w)
  xinput('reattach', 'Xvfb mouse', 'fixture pointer')
  for w in watchers:
    changed(w)

  # Change only the virtual server's physical size. A read-only inventory
  # must not itself trigger another inventory.
  runtime = stack.enter_context(tempfile.TemporaryDirectory())
  # Expose a virtual touchpad on the private X server, including FLOAT
  # and multi-byte profile properties. Compare the actual resulting values.
  def reset():
    for name,values in [('Send Events Modes Available',['1','0']),
                        ('Accel Profiles Available',['1','1','1']),
                        ('Accel Profile Enabled',['0','0','1']),
                        ('Natural Scrolling Enabled',['0']), ('Tapping Enabled',['0']),
                        ('Disable While Typing Enabled',['0'])]:
      xinput('set-prop','--type=int','--format=8','Xvfb mouse','libinput '+name,*values)
    xinput('set-prop','--type=float','Xvfb mouse','libinput Accel Speed','0')
  results=[]
  for cmd in [[sys.executable,'-B','../../system-settings/settings.py'],[sys.argv[1],'settings']]:
    reset()
    subprocess.run(cmd+['apply-x11-input'],env=env,check=True,timeout=5)
    results.append(xinput('list-props','Xvfb mouse'))
  assert results[0]==results[1]
  displays = subprocess.Popen([sys.argv[1], 'serve'], env=dict(env, XDG_RUNTIME_DIR=runtime),
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
  stack.callback(stop, displays)
  def frame():
    assert select.select([displays.stdout], [], [], 3)[0]
    return json.loads(displays.stdout.readline())
  assert frame()['event'] == 'ready'
  def subscribe(module, op):
    displays.stdin.write((json.dumps(dict(module=module, generation=1, op=op))+'\n').encode())
  subscribe('x11-input','start')
  assert frame()['data']=='ready'
  reference=json.loads(subprocess.check_output([sys.executable,'-S','../../system-settings/settings.py','describe-input'],env=env))
  assert 'acceleration' in reference['keys']
  assert frame()['data']==dict(snapshot=reference,reconnected=False)
  xinput('disable','Xvfb mouse')
  xinput('enable','Xvfb mouse')
  for w in watchers:
    changed(w)
    changed(w)
  assert frame()['data']==dict(snapshot=reference,reconnected=True)
  subscribe('x11-input','stop')
  assert frame()['event']=='stopped'
  displays.stdin.write(b'{"op":"start","module":"displays","generation":1}\n')
  assert frame()['data'] == 'ready'
  for args in (['--fbmm','315x237'], ['--query']):
    assert server.poll() is None
    subprocess.run(['xrandr', *args], env=env, check=True, timeout=3, stdout=subprocess.DEVNULL)
    if args == ['--query']:
      assert not select.select([displays.stdout], [], [], .4)[0]
    else:
      assert frame()['data'] == 'changed'
  displays.stdin.close()
  assert displays.wait(timeout=3) == 0
  prefs=Path(runtime)/'preferences.json'
  data=json.loads(Path('../../system-settings/preferences.json').read_text())
  def save(delay,rate):
    data['input'].update(repeatDelay=delay,repeatRate=rate)
    replacement=prefs.with_suffix('.tmp')
    replacement.write_text(json.dumps(data))
    replacement.replace(prefs)
  def repeat_line():
    return next(line for line in subprocess.check_output(['xset','q'],env=env,text=True).splitlines()
                if 'auto repeat delay:' in line)
  def expect(value):
    end=time.monotonic()+2
    while repeat_line()!=value:
      assert repeat.poll() is None and time.monotonic()<end,(value,repeat_line())
      time.sleep(.025)
  def set_repeat(delay,rate):
    subprocess.run(['xset','r','rate',str(delay),str(rate)],env=env,check=True)
    return repeat_line()
  first=set_repeat(480,35)
  second=set_repeat(340,25)
  save(480,35)
  local=dict(env,XDG_RUNTIME_DIR=runtime,DOTFILES_PREFERENCES=str(prefs))
  cmd=[sys.argv[1],'keyboard-repeat']
  repeat=subprocess.Popen(cmd,env=local)
  stack.callback(stop,repeat)
  expect(first)
  subprocess.run(cmd,env=local,check=True,timeout=2)
  set_repeat(300,17)
  expect(first)
  save(340,25)
  expect(second)
  server.terminate()
  server.wait(timeout=3)
  repeat.wait(timeout=3)
  for w in watchers:
    assert w.wait(timeout=3) != 0
    assert w.stdout.read() == b''
