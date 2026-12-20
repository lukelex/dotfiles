"""Run with dbus-run-session -- python3 tests/audio_resident.py target/debug/qs-backend."""
import contextlib
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time
import wave


def exercise(root, stack):
  bus = os.environ['DBUS_SESSION_BUS_ADDRESS']
  env = dict(PATH='/usr/bin:/bin', HOME=str(root), XDG_RUNTIME_DIR=str(root),
             PIPEWIRE_RUNTIME_DIR=str(root), PULSE_SERVER='unix:' + str(root/'pulse/native'),
             DBUS_SYSTEM_BUS_ADDRESS=bus, DBUS_SESSION_BUS_ADDRESS=bus)

  def start(*args):
    process = subprocess.Popen(args, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, bufsize=0)
    stack.callback(process.wait, timeout=4)
    stack.callback(process.terminate)
    return process

  def pactl(*args):
    return subprocess.check_output(['pactl', *args], env=env, timeout=4).strip()

  for command, socket in [('pipewire', 'pipewire-0'), ('pipewire-pulse', 'pulse/native')]:
    daemon = start(command)
    deadline = time.monotonic() + 5
    while not (root/socket).is_socket():
      assert time.monotonic() < deadline and daemon.poll() is None
      time.sleep(.02)
  pactl('load-module', 'module-null-sink', 'sink_name=fixture')
  policy = start('wireplumber', '-p', 'policy')
  deadline = time.monotonic() + 5
  while pactl('get-default-sink') != b'fixture':
    assert time.monotonic() < deadline and policy.poll() is None
    time.sleep(.05)

  backend = start(sys.argv[1], 'serve')

  def send(op, /, module='audio', **data):
    message = dict(module=module, generation=1, op=op, data=data)
    backend.stdin.write(json.dumps(message).encode() + b'\n')

  def receive(event='data', key=None, until=lambda data: True):
    deadline = time.monotonic() + 5
    while True:
      assert select.select([backend.stdout], [], [], max(0, deadline-time.monotonic()))[0]
      frame = json.loads(backend.stdout.readline())
      if event == 'stopped' and frame['event'] == 'data':
        continue
      assert frame['event'] == event, frame
      if (not key or key in frame['data']) and until(frame.get('data')):
        return frame.get('data')

  receive('ready')
  send('start')
  send('request', op='refresh', mixer=False)
  assert 'mixer' not in receive()
  send('request', op='refresh', mixer=True)
  output = receive(key='mixer')['mixer']['devices'][0]
  assert output['name'] == 'fixture'
  edit = dict(kind='output', operation='mute', token=output['token'], value=True)
  send('request', op='change', edit=edit)
  result = receive(key='changed')
  assert result['changed'] and result['mixer']['devices'][0]['muted']
  send('request', op='change', edit=dict(edit, token='stale'))
  assert not receive(key='changed')['changed']
  pactl('load-module', 'module-null-sink', 'sink_name=second')
  receive(until=lambda data: len(data['devices']['outputs']) == 2)
  send('request', op='switch', kind='sink', name='second')
  assert receive(key='switch')['switch'] == 0
  send('request', op='refresh', mixer=False)
  receive(until=lambda data: 'mixer' not in data and data['devices']['defaults']['default_sink_name'] == 'second')
  send('stop')
  receive('stopped')

  # Exercise the native decoder and playback lifecycle on a private null sink.
  path = root / 'alert.wav'
  with wave.open(str(path), 'wb') as sound:
    sound.setparams((1, 2, 8000, 0, 'NONE', 'not compressed'))
    sound.writeframes(bytes(3200))
  send('start', module='sounds')
  for i, preview in enumerate([True, False], 1):
    send('request', module='sounds', action='play', id=i, preview=preview, path=str(path))
    assert receive() == dict(id=i, preview=preview, ok=True)
  send('request', module='sounds', action='play', id=3, preview=True, path=str(root/'missing'))
  assert receive() == dict(id=3, preview=True, ok=False)
  send('stop', module='sounds')
  receive('stopped')


if __name__ == '__main__':
  with tempfile.TemporaryDirectory() as directory, contextlib.ExitStack() as processes:
    exercise(Path(directory), processes)
