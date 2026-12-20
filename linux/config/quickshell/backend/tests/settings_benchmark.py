"""Compare two release directories on the same desktop, using read-only requests."""
from argparse import ArgumentParser
import json
from pathlib import Path
import resource
from statistics import median
import subprocess
import time


def cpu_ms():
  usage = resource.getrusage(resource.RUSAGE_CHILDREN)
  return 1000 * (usage.ru_stime + usage.ru_utime)


def compare(builds, binary, args, rounds, batch):
  def read(index):
    return subprocess.check_output([builds[index] / binary, *args], input=b'{}\n', timeout=20)

  before, after = read(0), read(1)
  if before != after and (not before or not after or json.loads(before) != json.loads(after)):
    raise ValueError(f'Different responses for {args}; check for concurrent changes')
  samples = [[], []]
  for i in range(rounds):
    for index in (i % 2, 1 - i % 2):
      start, wall = cpu_ms(), time.monotonic()
      for _ in range(batch):
        read(index)
      samples[index].append(((cpu_ms() - start) / batch, 1000 * (time.monotonic() - wall) / batch))
  print(' '.join(args), *(f'{median(cpu):.3f} CPU / {median(wall):.3f} elapsed ms'
                          for cpu, wall in (zip(*rows) for rows in samples)))


if __name__ == '__main__':
  parser = ArgumentParser(description=__doc__)
  parser.add_argument('builds', type=Path, nargs=2, metavar=('OLD', 'NEW'))
  builds = parser.parse_args().builds
  for page in ('date_time', 'startup_apps', 'updates', 'appearance', 'default_apps', 'user_environment'):
    compare(builds, 'qs-desktop', [page, 'read'], 7, 8)
  for action in ('validate', 'describe'):
    compare(builds, 'qs-backend', ['settings', action], 9, 40)
