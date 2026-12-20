"""Run with dbus-run-session -- python3 tests/worker_benchmark.py OLD NEW ..."""
import json
import os
from pathlib import Path
import random
import select
from statistics import median
import subprocess
import sys


def measure(binary):
  env = dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS='unix:path=/nonexistent', I3SOCK='/nonexistent')
  with subprocess.Popen([binary, 'serve'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        bufsize=0, env=env) as proc:
    root = Path('/proc') / str(proc.pid)

    def receive():
      assert select.select([proc.stdout], [], [], 5)[0], 'worker timeout'
      return json.loads(proc.stdout.readline())

    def cpu():
      return sum(int(f.read_text().split()[0]) for f in root.glob('task/*/schedstat'))

    def send(module, op, seq):
      frame = dict(module=module, generation=1, op=op, data=dict(id=seq))
      proc.stdin.write((json.dumps(frame) + '\n').encode())

    assert receive()['event'] == 'ready'
    result = {}
    # Idle subscriptions exercise worker allocation without invoking external tools.
    for module in ['inhibitors', 'i3-layout', 'headset', 'brightness', 'vpn', 'timezone-safety']:
      send(module, 'start', 0)
    for module in ['system', 'i3-mode', 'open-effects']:
      send(module, 'start', 0)
      for seq in range(221):
        if seq == 21:
          start = cpu()
        send(module, 'request', seq)
        frame = receive()
        assert frame['module'] == module and frame['data']['id'] == seq
        assert (frame['data']['code'] == 0) == (module == 'system')
      result[module + '_us'] = (cpu() - start) / 200000
    for line in (root / 'smaps_rollup').read_text().splitlines():
      if line.startswith(('Anonymous:', 'Pss:')):
        result[line.split(':')[0] + '_KiB'] = int(line.split()[1])
    proc.stdin.close()
    assert proc.wait(5) == 0
    return result


if __name__ == '__main__':
  builds = {name: [] for name in sys.argv[1:]}
  rng = random.Random(42)
  for _ in range(9):
    for name in rng.sample(list(builds), len(builds)):
      builds[name].append(measure(name))
  for name, rows in builds.items():
    print(name, {key: round(median(r[key] for r in rows), 2) for key in rows[0]})
