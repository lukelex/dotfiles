"""dbus-run-session -- python3 tests/storage_benchmark.py OLD NEW (read-only inventory)."""
import json
import os
from pathlib import Path
import resource
import select
from statistics import median
import subprocess
import sys
import tempfile


def cpu():
  r = resource.getrusage(resource.RUSAGE_CHILDREN)
  return 1000 * (r.ru_utime + r.ru_stime)


def measure(binary, root):
  prefs = root / 'prefs'
  data = json.loads(Path('../../system-settings/preferences.json').read_bytes())
  prefs.write_text(json.dumps(data))
  env = dict(os.environ, DOTFILES_PREFERENCES=str(prefs),
             DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
  start = cpu()
  with subprocess.Popen([binary, 'usb-storage', 'watch'], env=env, stdout=subprocess.PIPE) as proc:
    try:
      for i in range(9):
        if i:
          data['storage']['usbAutomount'] = not data['storage']['usbAutomount']
          (root / 'next').write_text(json.dumps(data))
          (root / 'next').replace(prefs)
        assert select.select([proc.stdout], [], [], 5)[0]
        state = json.loads(proc.stdout.readline())
        assert state['automount'] == data['storage']['usbAutomount']
    finally:
      proc.terminate()
  return cpu() - start


with tempfile.TemporaryDirectory() as directory:
  results = {b: [] for b in sys.argv[1:]}
  for i in range(5):
    for binary in list(results)[::1 if i % 2 == 0 else -1]:
      results[binary].append(measure(binary, Path(directory)))
  for binary, samples in results.items():
    print(binary, median(samples), 'CPU ms including startup')
