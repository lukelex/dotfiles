"""Compare XI2 events on Xvfb's virtual mouse, never on the session display."""
from contextlib import ExitStack
import os
import select
import subprocess
import sys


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
  server.terminate()
  server.wait(timeout=3)
  for w in watchers:
    assert w.wait(timeout=3) != 0
    assert w.stdout.read() == b''
