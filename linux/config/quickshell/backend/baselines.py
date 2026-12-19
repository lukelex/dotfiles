"""Read-only Python baselines for modules awaiting a Rust implementation."""
import json
import os
from pathlib import Path
import resource
import select
from statistics import median
import subprocess
import sys
import time

from benchmark import ROOT, report, bluetooth


def idle(pid):
  start = time.monotonic()
  cpu, *mem = report(pid)
  samples = [mem]
  for _ in range(13):
    time.sleep(1)
    end, *mem = report(pid)
    samples.append(mem)
  print('CPU %', (end - cpu) / 1e7 / (time.monotonic() - start),
        'RSS/PSS/private KiB', list(map(median, zip(*samples))))


def storage():
  command = [sys.executable, '-B', '-S', ROOT.parent.parent / 'system-settings/usb-storage.py', 'snapshot']
  rows = []
  for _ in range(15):
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.monotonic()
    with subprocess.Popen(command, stdout=subprocess.PIPE) as child:
      if not select.select([child.stdout], [], [], 15)[0]:
        child.kill()
        raise TimeoutError('snapshot timed out')
      output = child.stdout.read()
      _, status, usage = os.wait4(child.pid, 0)
      child.returncode = os.waitstatus_to_exitcode(status)
    elapsed = time.monotonic() - start
    if child.returncode or 'devices' not in json.loads(output):
      raise RuntimeError('invalid snapshot')
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu = after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime
    rows.append((elapsed * 1000, cpu * 1000, usage.ru_maxrss))
  print('USB wall ms / CPU ms / peak RSS KiB', list(map(median, zip(*rows))))


if __name__ == '__main__':
  storage()
  for proc in Path('/proc').glob('[0-9]*'):
    try:
      if os.fsencode(ROOT.parent.parent / 'system-settings/x11_input.py') in (proc / 'cmdline').read_bytes().split(b'\0'):
        print('X11 (existing watcher)')
        idle(int(proc.name))
        break
    except OSError:
      continue
  else:
    print('X11 watcher unavailable')
  bluetooth()
