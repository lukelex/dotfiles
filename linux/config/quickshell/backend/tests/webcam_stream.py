"""Run both heartbeat loops against the same synthetic sysfs and proc trees."""
from contextlib import ExitStack
import json
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time

from benchmark import FIXTURE, PYTHON


def observe(child, expected):
  deadline = time.monotonic() + 4
  while (remaining := deadline - time.monotonic()) > 0:
    if not select.select([child.stdout], [], [], remaining)[0]:
      break
    if json.loads(child.stdout.readline()) == expected:
      return
  raise AssertionError('webcam state did not converge before the watchdog deadline')


with tempfile.TemporaryDirectory() as directory, ExitStack() as stack:
  root = Path(directory)
  sysfs, proc = root / 'sys', root / 'proc'
  sysfs.mkdir()
  fd = proc / '123/fd'
  fd.mkdir(parents=True)
  (fd.parent / 'comm').write_text('viewer')
  camera = sysfs / 'video987654321'
  device = '/dev/' + camera.name
  expected = [{'devicePath': device, 'deviceName': 'Fixture', 'name': 'viewer'}]
  watchers = []
  for command in ([sys.executable, '-S', '-c', FIXTURE, PYTHON, sysfs, proc],
                  [sys.argv[1], 'webcam-fixture', sysfs, proc]):
    child = stack.enter_context(subprocess.Popen(command, stdout=subprocess.PIPE, bufsize=0))
    stack.callback(child.terminate)
    watchers.append(child)

  def check(state):
    for child in watchers:
      observe(child, state)

  check([])
  start = time.monotonic()
  check([])
  assert 0.5 < time.monotonic() - start < 3
  (fd / '1').symlink_to(device)
  camera.mkdir()
  (camera / 'name').write_text('Fixture')
  (camera / 'index').write_text('0')
  check(expected)
  (camera / 'index').unlink()
  check([])
  (camera / 'index').write_text('0')
  check(expected)
  (fd / '1').unlink()
  check([])
