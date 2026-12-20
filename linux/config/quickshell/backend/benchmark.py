"""Compare persistent monitors. Never open a camera or print consumer names."""
import argparse
from contextlib import ExitStack
import json
import os
import resource
from pathlib import Path
import select
import shutil
from statistics import median
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import threading

ROOT = Path(__file__).resolve().parent
PYTHON = ROOT.parent / 'scripts/webcam-status.py'
RUST = ROOT / 'target/release/qs-backend'
FIXTURE = '''
import json, runpy, sys
from pathlib import Path
samples = runpy.run_path(sys.argv[1])['samples']
for sample in samples(Path(sys.argv[2]), Path(sys.argv[3])):
  print(json.dumps(sample), flush=True)
'''


def fixture(root):
  node = root / 'sys/video0'
  node.mkdir(parents=True)
  (node / 'index').write_text('0')
  (node / 'name').write_text('Fixture')
  for pid in range(128):
    process = root / 'proc' / str(pid + 1)
    (process / 'fd').mkdir(parents=True)
    for fd in range(64):
      (process / 'fd' / str(fd)).symlink_to('socket:[123]')
  (process / 'comm').write_text('viewer')
  (process / 'fd/64').symlink_to('/dev/video0')


def report(pid):
  proc = Path('/proc') / str(pid)
  cpu = int((proc / 'schedstat').read_text().split()[0])
  mem = {line.split(':')[0]: int(line.split()[1])
         for line in (proc / 'smaps_rollup').read_text().splitlines()[1:]}
  return cpu, mem['Rss'], mem['Pss'], mem['Private_Clean'] + mem['Private_Dirty']


def measure(command, seconds, expected):
  start = time.monotonic()
  with subprocess.Popen(command, stdout=subprocess.PIPE, bufsize=0) as child:
    try:
      memory = []
      while True:
        if not select.select([child.stdout], [], [], 5)[0]:
          raise TimeoutError('watchdog expired')
        if json.loads(child.stdout.readline()) != expected:
          raise RuntimeError('unexpected camera activity or incorrect output')
        now = time.monotonic()
        cpu, *mem = report(child.pid)
        if not memory:
          first, initial_cpu = now, cpu
        memory.append(mem)
        elapsed = now - first
        if elapsed >= seconds - 0.05:
          return dict(first_ms=(first-start)*1000, cpu_pct=(cpu-initial_cpu)/1e7/elapsed,
                      **dict(zip(['rss_kib', 'pss_kib', 'private_kib'], map(median, zip(*memory)))))
    finally:
      child.terminate()


def measure_x11(command, seconds):
  with subprocess.Popen(command, stdout=subprocess.PIPE) as child:
    try:
      time.sleep(0.5)
      if child.poll() is not None:
        raise RuntimeError('X11 watcher failed to start')
      start = time.monotonic()
      initial_cpu = report(child.pid)[0]
      memory = []
      for _ in range(seconds):
        if select.select([child.stdout], [], [], 1)[0]:
          raise RuntimeError('X11 watcher exited or input changed during idle run')
        cpu, *mem = report(child.pid)
        memory.append(mem)
      elapsed = time.monotonic() - start
      child.stdout.close()
      if child.wait(timeout=3) != 0:
        raise RuntimeError('watcher did not exit cleanly on pipe close')
      return dict(cpu_pct=(cpu-initial_cpu)/1e7/elapsed,
                  **dict(zip(['rss_kib', 'pss_kib', 'private_kib'], map(median, zip(*memory)))))
    finally:
      if child.poll() is None:
        child.terminate()


def compare(mode, commands, args, measure_command):
  results = {name: [] for name in commands}
  for run in range(args.runs):
    for name in (reversed(commands) if run % 2 else commands):
      row = measure_command(commands[name])
      results[name].append(row)
      print(mode, name, run + 1, json.dumps(row), flush=True)
  for name, rows in results.items():
    print(mode, name, 'median', {key: round(median(row[key] for row in rows), 4)
                                 for key in rows[0]}, flush=True)


def bluez(address, agents=None):
  from gi.repository import Gio, GLib
  flags = Gio.DBusConnectionFlags
  bus = Gio.DBusConnection.new_for_address_sync(address, flags.AUTHENTICATION_CLIENT | flags.MESSAGE_BUS_CONNECTION, None, None)
  bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                'RequestName', GLib.Variant('(su)', ('org.bluez', 0)), None, 0, 3000, None)

  def reply(connection, sender, path, interface, method, params, invocation):
    if method == 'RegisterAgent' and agents is not None:
      agents.append(sender)
    value = GLib.Variant('(a{oa{sa{sv}}})', ({},)) if method == 'GetManagedObjects' else None
    invocation.return_value(value)

  for path, interface, methods in [
    ('/', 'org.freedesktop.DBus.ObjectManager', '<method name="GetManagedObjects"><arg type="a{oa{sa{sv}}}" direction="out"/></method>'),
    ('/org/bluez', 'org.bluez.AgentManager1', '<method name="RegisterAgent"><arg type="o"/><arg type="s"/></method><method name="UnregisterAgent"><arg type="o"/></method>'),
  ]:
    xml = f'<node><interface name="{interface}">{methods}</interface></node>'
    bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], reply, None, None)
  loop = GLib.MainLoop()
  threading.Thread(target=loop.run, daemon=True).start()
  return bus, loop


def measure_agent(command, env, seconds):
  start = time.monotonic()
  with subprocess.Popen(command, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as agent:
    try:
      if not select.select([agent.stdout], [], [], 5)[0] or json.loads(agent.stdout.readline())['event'] != 'ready':
        raise RuntimeError('agent did not register on private bus')
      ready = time.monotonic()
      initial_cpu = report(agent.pid)[0]
      memory = []
      for _ in range(seconds):
        if select.select([agent.stdout], [], [], 1)[0]:
          raise RuntimeError('unexpected event during idle run')
        cpu, *mem = report(agent.pid)
        memory.append(mem)
      elapsed = time.monotonic() - ready
      return dict(first_ms=(ready-start)*1000, cpu_pct=(cpu-initial_cpu)/1e7/elapsed,
                  **dict(zip(['rss_kib', 'pss_kib', 'private_kib'], map(median, zip(*memory)))))
    finally:
      try:
        agent.communicate(b'{"action":"shutdown"}\n', timeout=3)
      except subprocess.TimeoutExpired:
        agent.kill()
        agent.communicate()
        raise


def measure_group(combined, env, seconds, modules):
  before = resource.getrusage(resource.RUSAGE_CHILDREN)
  started = time.monotonic()
  memory = []
  with ExitStack() as stack:
    children = {}
    for name in (['serve'] if combined else modules):
      cmd = [RUST, name] + (['watch'] if name == 'usb-storage' else [])
      child = stack.enter_context(subprocess.Popen(cmd, env=env, stdin=subprocess.PIPE,
                                                  stdout=subprocess.PIPE, bufsize=0))
      stack.callback(child.kill)
      children[child.stdout] = (name, child)
    if combined:
      for name in modules:
        child.stdin.write(json.dumps(dict(module=name, op='start', generation=1)).encode() + b'\n')
    # Standalone X11 only emits on input changes; validate it stays running.
    ready = set() if combined else {'x11-input'}.intersection(modules)
    deadline = started + seconds
    heartbeat = started
    while time.monotonic() < deadline:
      pipes = select.select(list(children), [], [], max(0, min(5, deadline-time.monotonic())))[0]
      if time.monotonic() - heartbeat > 5:
        raise RuntimeError('missed webcam heartbeat')
      for pipe in pipes:
        name, _ = children[pipe]
        raw = pipe.readline()
        if not raw:
          raise RuntimeError(f'{name} exited early')
        payload = json.loads(raw)
        if combined:
          if payload['event'] == 'ready':
            continue
          if payload['event'] != 'data':
            raise RuntimeError('unexpected worker state')
          name, payload = payload['module'], payload['data']
        if name == 'webcam':
          if payload != []:
            raise RuntimeError('webcam not idle')
          heartbeat = time.monotonic()
          if len(ready) == len(modules):
            samples = [report(proc.pid)[1:] for _, proc in children.values()]
            memory.append(list(map(sum, zip(*samples))))
        elif name == 'bluetooth' and payload.get('event') != 'ready':
          raise RuntimeError('unexpected Bluetooth event')
        elif name == 'usb-storage' and 'devices' not in payload:
          raise RuntimeError('invalid inventory')
        elif name == 'x11-input' and payload != 'ready' and payload.get('reconnected') is not False:
          raise RuntimeError('X11 input changed')
        ready.add(name)
    if not memory:
      raise RuntimeError('incomplete monitor startup')
    for name, proc in children.values():
      proc.stdin.close()
      if name not in ('serve', 'bluetooth'):
        proc.stdout.close()
    for name, proc in children.values():
      if proc.wait(timeout=5) != 0:
        raise RuntimeError(f'{name} shutdown failed')
  elapsed = time.monotonic() - started
  after = resource.getrusage(resource.RUSAGE_CHILDREN)
  cpu = after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime
  return dict(cpu_pct=cpu*100/elapsed, voluntary_switches_s=(after.ru_nvcsw-before.ru_nvcsw)/elapsed,
              **dict(zip(['rss_kib', 'pss_kib', 'private_kib'], map(median, zip(*memory)))))


def bluetooth(args=None):
  with TemporaryDirectory() as tmp, subprocess.Popen(
      ['dbus-daemon', '--session', '--nofork', '--print-address=1', '--address=unix:dir=' + tmp],
      stdout=subprocess.PIPE) as daemon:
    try:
      address = daemon.stdout.readline().decode().strip()
      if not address:
        raise RuntimeError('missing private bus')
      bus, loop = bluez(address)
      env = dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=address)
      python = [sys.executable, ROOT.parent / 'bluetooth-agent.py']
      if args and args.module == 'combined':
        modules = {'all': ['webcam', 'x11-input', 'bluetooth', 'usb-storage'],
                   'desktop': ['webcam', 'x11-input'], 'camera': ['webcam']}[args.profile]
        compare(args.profile, {'separate': False, 'combined': True}, args,
                lambda combined: measure_group(combined, env, args.seconds, modules))
      elif args:
        compare('bluetooth-idle', {'python': python, 'rust': [RUST, 'bluetooth']}, args,
                lambda cmd: measure_agent(cmd, env, args.seconds))
      else:
        print('Bluetooth (empty private bus)', measure_agent(python, env, 13))
      loop.quit()
      bus.close_sync(None)
    finally:
      daemon.terminate()


def measure_storage(command, seconds, reference):
  # Include all reaped children (settings validation, lsblk, findmnt and timeout).
  before = resource.getrusage(resource.RUSAGE_CHILDREN)
  start = time.monotonic()
  end = start + seconds
  count = 0
  private = 0
  if command[-1] == 'watch':
    with subprocess.Popen(command, stdout=subprocess.PIPE, bufsize=0) as child:
      try:
        if not select.select([child.stdout], [], [], 15)[0]:
          raise TimeoutError('storage startup timed out')
        state = json.loads(child.stdout.readline())
        first = time.monotonic() - start
        for disk in state['devices']:
          for volume in disk['volumes']:
            volume.pop('diskSequence', None)
        for mount in state['fstabMounts']:
          mount.pop('mountId', None)
        if state != reference:
          raise RuntimeError('storage snapshot mismatch')
        count = 1
        private = report(child.pid)[-1]
        if select.select([child.stdout], [], [], max(0, end - time.monotonic()))[0]:
          raise RuntimeError('storage changed during idle benchmark')
        child.stdout.close()
        if child.wait(timeout=3):
          raise RuntimeError('watcher shutdown failed')
      finally:
        if child.poll() is None:
          child.kill()
  else:
    # Model the immediate page-open read and the existing 2.5 second timer.
    while time.monotonic() < end:
      state = json.loads(subprocess.check_output(command, timeout=15))
      if not count:
        first = time.monotonic() - start
      if state != reference:
        raise RuntimeError('storage changed during idle benchmark')
      count += 1
      time.sleep(max(0, min(end, start + count * 2.5) - time.monotonic()))
  elapsed = time.monotonic() - start
  after = resource.getrusage(resource.RUSAGE_CHILDREN)
  cpu = after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime
  return dict(first_ms=first*1000, cpu_pct=cpu*100/elapsed, outputs=count, between_reads_private_kib=private)


def isolated_camera(args):
  # Keep the host process tree for descriptor scans, but never count a user's
  # camera session as a benchmark event. Use distinct names even in /proc.
  with TemporaryDirectory() as tmp:
    root = Path(tmp)
    devices = root / 'video4linux'
    module = root / 'uvcvideo'
    module.mkdir()
    (module / 'refcnt').write_text('0')
    bind = []
    for index in range(2):
      name = f'video-bench-{os.getpid()}-{index}'
      node = devices / name
      driver = node / 'device/driver'
      driver.mkdir(parents=True)
      (driver / 'module').symlink_to(module)
      (node / 'index').write_text('0')
      (node / 'name').write_text('Fixture')
      (root / name).touch()
      bind.extend(['--ro-bind', root / name, '/dev/' + name])
    # Freeze the executable for all alternating runs, even across rebuilds.
    release = root / 'release'
    release.mkdir()
    shutil.copy(RUST, release)
    work = root / 'work'
    work.mkdir()
    print('Isolated camera: two idle UVC fixtures, host /proc', flush=True)
    subprocess.run(['bwrap', '--die-with-parent', '--ro-bind', '/', '/', '--dev', '/dev',
                    '--bind', work, work, '--setenv', 'TMPDIR', work,
                    '--ro-bind', devices, '/sys/class/video4linux', *bind,
                    '--ro-bind', release, RUST.parent, sys.executable, '-B', __file__,
                    '--module', args.module, '--profile', args.profile,
                    '--runs', str(args.runs), '--seconds', str(args.seconds)], check=True)


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('--seconds', type=int, default=600)
  parser.add_argument('--runs', type=int, default=3)
  parser.add_argument('--isolated-camera', action='store_true',
                      help='use two synthetic idle UVC nodes in a private mount namespace')
  parser.add_argument('--profile', choices=['all', 'desktop', 'camera'], default='all',
                      help='active monitors for the combined comparison')
  parser.add_argument('--module', choices=['webcam', 'x11-input', 'bluetooth', 'usb-storage', 'combined'], default='webcam')
  args = parser.parse_args()
  if args.seconds < 4 or args.runs < 1:
    parser.error('need at least four seconds and one run')
  if args.isolated_camera:
    if args.module not in ('webcam', 'combined'):
      parser.error('--isolated-camera requires webcam or combined')
    return isolated_camera(args)
  if args.module == 'usb-storage':
    python = [sys.executable, '-B', '-S', ROOT.parent.parent / 'system-settings/usb-storage.py', 'snapshot']
    reference = json.loads(subprocess.check_output(python, timeout=15))
    commands = {'python': python, 'rust': [RUST, 'usb-storage', 'watch']}
    return compare('storage-visible', commands, args, lambda cmd: measure_storage(cmd, args.seconds, reference))
  if args.module == 'combined' and args.profile != 'camera' and os.getenv('XDG_SESSION_TYPE') != 'x11':
    parser.error('comparison includes the X11 watcher; use --profile camera instead')
  if args.module in ('bluetooth', 'combined'):
    return bluetooth(args)
  if args.module == 'x11-input':
    if os.getenv('XDG_SESSION_TYPE') != 'x11':
      parser.error('X11 session required')
    commands = {'python': [sys.executable, '-S', ROOT.parent.parent / 'system-settings/x11_input.py'],
                'rust': [RUST, 'x11-input']}
    return compare('x11-idle', commands, args, lambda cmd: measure_x11(cmd, args.seconds))
  with TemporaryDirectory() as directory:
    root = Path(directory)
    fixture(root)
    paths = [root / 'sys', root / 'proc']
    for mode, commands, expected in [
      ('idle', {'python': [sys.executable, '-S', PYTHON], 'rust': [RUST, 'webcam']}, []),
      ('fixture-active', {'python': [sys.executable, '-S', '-c', FIXTURE, PYTHON, *paths],
                          'rust': [RUST, 'webcam-fixture', *paths]},
       [{'name': 'viewer', 'devicePath': '/dev/video0', 'deviceName': 'Fixture'}]),
    ]:
      compare(mode, commands, args, lambda cmd: measure(cmd, args.seconds, expected))


if __name__ == '__main__':
  main()
