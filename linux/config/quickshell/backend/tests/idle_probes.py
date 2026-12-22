"""Compare idle probes with no headset, firmware profile or effects daemon.

Usage: python3 -B tests/idle_probes.py OLD_BINARY target/release/qs-backend
"""
from collections import Counter
from contextlib import ExitStack
import json
from pathlib import Path
import select
import subprocess
import sys
import time


def sample(path):
  tasks = list((path/'task').iterdir())
  return (len(tasks),
          sum(int((task/'schedstat').read_text().split()[0]) for task in tasks),
          sum(int((task/'status').read_text().split('\nvoluntary_ctxt_switches:')[1].split()[0])
              for task in tasks))


def receive(proc, timeout):
  if not select.select([proc.stdout], [], [], timeout)[0]:
    return None
  return json.loads(proc.stdout.readline())


def start(stack, binary):
  cmd = ['bwrap', '--unshare-all', '--die-with-parent', '--ro-bind', '/usr', '/usr',
         '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib', '/lib64',
         '--ro-bind', '/etc', '/etc', '--dev', '/dev', '--proc', '/proc',
         '--tmpfs', '/sys', '--tmpfs', '/tmp', '--ro-bind', binary, '/backend',
         '--clearenv', '--setenv', 'PATH', '/usr/bin', '--setenv', 'HOME', '/tmp',
         'dbus-run-session', '--', '/backend', 'serve']
  # Find the backend under bwrap and dbus-run-session in the host PID namespace.
  proc = stack.enter_context(subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                             bufsize=0))
  stack.callback(proc.stdin.close)
  assert receive(proc, 5)['event'] == 'ready'
  for module in ['sounds', 'open-effects', 'headset', 'power-profile']:
    def send(op):
      request = dict(module=module, op=op, generation=1, data=dict(id=1))
      proc.stdin.write(json.dumps(request).encode() + b'\n')
    send('start')
    if module != 'sounds':
      send('request')
      reply = receive(proc, 5)
      assert reply['module'] == module and reply['event'] == 'data', reply
  pids = [proc.pid]
  for pid in pids:
    task = Path(f'/proc/{pid}/task/{pid}')
    if (task/'comm').read_text().strip() == 'backend':
      return proc, task.parent.parent
    pids.extend(map(int, (task/'children').read_text().split()))
  raise RuntimeError('Missing backend process')


if __name__ == '__main__':
  with ExitStack() as stack:
    children = []
    for binary in sys.argv[1:]:
      proc, path = start(stack, Path(binary).resolve())
      children.append((binary, proc, path, Counter()))
    before = [sample(path) for _, _, path, _ in children]
    end = time.monotonic() + 62
    while (left := end - time.monotonic()) > 0:
      ready = select.select([proc.stdout for _, proc, _, _ in children], [], [], left)[0]
      for _, proc, _, counts in children:
        if proc.stdout in ready:
          counts[receive(proc, 0)['module']] += 1
    for (binary, proc, path, counts), (_, cpu, switches) in zip(children, before):
      threads, final_cpu, final_switches = sample(path)
      print(binary, dict(threads=threads, cpu_ms=(final_cpu-cpu)/1e6,
                         voluntary_switches=final_switches-switches, periodic_replies=dict(counts)))
