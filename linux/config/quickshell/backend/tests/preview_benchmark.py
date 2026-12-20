"""Compare ImageMagick and the resident metadata channel on identical images.

Run from backend/: python3 -B tests/preview_benchmark.py target/release/qs-backend
Append --information to also time local system inventory with fastfetch and Rust.
"""
from pathlib import Path
import json
import resource
import select
import statistics
import subprocess
import sys
import tempfile
import time


def run(binary, files):
  with subprocess.Popen([binary, 'serve'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        bufsize=0) as server:
    def receive():
      assert select.select([server.stdout], [], [], 5)[0], 'metadata worker timeout'
      return json.loads(server.stdout.readline())

    def send(op, data=None):
      frame = dict(module='wallpaper-preview', generation=1, op=op, data=data)
      server.stdin.write(json.dumps(frame).encode() + b'\n')

    assert receive()['event'] == 'ready'
    send('start')
    times = {'identify': [], 'resident': []}
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    for i in range(6 * len(files)):
      path = files[i % len(files)]
      for name in (list(times) if i % 2 else reversed(times)):
        start = time.perf_counter_ns()
        if name == 'identify':
          raw = subprocess.check_output(['magick', 'identify', '-ping', '-format',
                                         '%w %h', str(path) + '[0]'], timeout=4)
          size = list(map(int, raw.split()))
        else:
          send('request', dict(id=i, path=str(path)))
          reply = receive()['data']
          assert reply['id'] == i
          size = reply['size']
        assert size == [320, 180], (path, name, size)
        if i >= len(files):
          times[name].append((time.perf_counter_ns() - start) / 1e6)
    send('stop')
    assert receive()['event'] == 'stopped'
    child = resource.getrusage(resource.RUSAGE_CHILDREN)
    server.stdin.close()
    assert server.wait(timeout=5) == 0
    final = resource.getrusage(resource.RUSAGE_CHILDREN)
    for name, before, after in [('identify', usage, child), ('resident', child, final)]:
      cpu = (after.ru_utime + after.ru_stime) - (before.ru_utime + before.ru_stime)
      print(name, 'median ms', round(statistics.median(times[name]), 3),
            'total CPU ms (including startup and warmup)', round(cpu * 1000, 2))


def information(binary):
  # Time the full subscription round trip. Only report durations; inventory
  # contains local identifiers. Neither measurement includes UI rendering.
  times = {'fastfetch': [], 'information': []}
  with subprocess.Popen([binary, 'serve'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        bufsize=0) as server:
    def receive(event):
      assert select.select([server.stdout], [], [], 15)[0], 'inventory worker timeout'
      frame = json.loads(server.stdout.readline())
      assert frame['event'] == event
      return frame.get('data')

    receive('ready')
    for i in range(11):
      for name in (list(times) if i % 2 else reversed(times)):
        start = time.perf_counter_ns()
        if name == 'fastfetch':
          data = subprocess.check_output(['fastfetch', '--config', 'none', '--structure',
            'Title:OS:Host:Kernel:Uptime:Packages:DE:WM:CPU:GPU:Memory:Swap:Disk',
            '--format', 'json'], timeout=15)
          assert json.loads(data)
        else:
          frame = dict(module=name, generation=i+1)
          server.stdin.write(json.dumps(dict(frame, op='start')).encode() + b'\n')
          assert receive('data')['groups']
          server.stdin.write(json.dumps(dict(frame, op='stop')).encode() + b'\n')
          receive('stopped')
        if i:
          times[name].append((time.perf_counter_ns() - start) / 1e6)
    server.stdin.close()
    assert server.wait(timeout=5) == 0
  for name, rows in times.items():
    print(name, 'median ms', round(statistics.median(rows), 3))


if __name__ == '__main__':
  with tempfile.TemporaryDirectory() as tmp:
    files = [Path(tmp) / ('sample image.' + ext) for ext in ('png', 'jpg', 'gif', 'webp', 'bmp')]
    for file in files:
      subprocess.run(['magick', '-size', '320x180', 'xc:blue', file], check=True)
    run(sys.argv[1], files)
  if '--information' in sys.argv:
    information(sys.argv[1])
