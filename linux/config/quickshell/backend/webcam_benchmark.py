"""Compare two builds against the host process tree, without using a camera."""
import argparse
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from benchmark import RUST, compare, measure


def active(args, builds):
  # Only the mock viewer needs a private /dev. Its real descriptor is visible
  # to both monitors through /proc. Use a name distinct from the host cameras.
  with TemporaryDirectory() as tmp:
    root = Path(tmp)
    name = f'video-fixture-{os.getpid()}'
    device = '/dev/' + name
    node = root / name
    node.mkdir()
    (node / 'index').write_text('0')
    (node / 'name').write_text('Fixture')
    ordinary = root / 'ordinary'
    ordinary.touch()
    viewer = '''import os, stat, sys
path = sys.argv[1]
if not stat.S_ISREG(os.stat(path).st_mode):
  raise RuntimeError("Expected a regular file")
with open(path) as handle:
  print(os.path.basename(os.readlink('/proc/self/exe')), flush=True)
  sys.stdin.read()
'''
    command = ['bwrap', '--die-with-parent', '--ro-bind', '/usr', '/usr',
               '--symlink', 'usr/lib', '/lib64', '--symlink', 'usr/lib', '/lib',
               '--ro-bind', '/proc', '/proc', '--dev', '/dev',
               '--ro-bind', ordinary, device, '--chdir', '/', 'python3', '-IS', '-c', viewer, device]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as child:
      try:
        app = child.stdout.readline().strip()
        if not app:
          raise RuntimeError('Mock viewer failed to start')
        expected = [dict(name=app, devicePath=device, deviceName='Fixture')]
        compare('active-host', {key: [binary, 'webcam-fixture', root, '/proc']
                                for key, binary in builds.items()}, args,
                lambda cmd: measure(cmd, args.seconds, expected))
      finally:
        child.stdin.close()


if __name__ == '__main__':
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('before', type=Path)
  parser.add_argument('--after', type=Path, default=RUST)
  parser.add_argument('--runs', type=int, default=3)
  parser.add_argument('--seconds', type=int, default=61)
  parser.add_argument('--mode', choices=['idle', 'active', 'both'], default='both')
  args = parser.parse_args()
  if args.seconds < 5 or args.runs < 1:
    parser.error('need at least five seconds and one run')
  builds = {'before': args.before.resolve(), 'after': args.after.resolve()}
  if args.mode != 'active':
    compare('idle-host', {key: [binary, 'webcam'] for key, binary in builds.items()}, args,
            lambda cmd: measure(cmd, args.seconds, []))
  if args.mode != 'idle':
    active(args, builds)
