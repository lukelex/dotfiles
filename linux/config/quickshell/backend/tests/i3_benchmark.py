"""python3 tests/i3_benchmark.py OLD NEW: private i3 socket and synthetic trees."""
import json
import os
from pathlib import Path
import socket
from statistics import median
import struct
import subprocess
import sys
import tempfile


def measure(binary, server, count, workspace):
  env = dict(os.environ, I3SOCK=server.getsockname())
  nodes = [dict(id=i, type='con', name='private title', focused=i == count,
                window_properties={'class': 'Terminal', 'instance': 'terminal'},
                rect=dict(x=0, y=0, width=100, height=100), nodes=[], floating_nodes=[],
                marks=[], layout='splith', border='pixel') for i in range(1, count+1)]
  tree = dict(type='workspace', layout='tabbed', nodes=nodes)
  if workspace:
    # Keep notify-send out of the measurement. A final focus event is the barrier.
    env.update(PATH='/nonexistent', HOME='/nonexistent')
    with subprocess.Popen([binary, 'helper', 'i3-workspaces'], env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
      with server.accept()[0] as peer:
        _, length, _ = struct.unpack('=6sII', peer.recv(14, socket.MSG_WAITALL))
        peer.recv(length, socket.MSG_WAITALL)
        def frame(kind, data):
          body = json.dumps(data).encode()
          return struct.pack('=6sII', b'i3-ipc', len(body), kind) + body
        peer.sendall(frame(2, dict(success=True)))
        event = frame(1 << 31, dict(change='urgent', current=tree))
        root = Path(f'/proc/{proc.pid}')
        def cpu():
          return int((root/'schedstat').read_text().split()[0])
        start = cpu()
        for _ in range(100):
          peer.sendall(event)
        peer.sendall(frame(1 << 31, dict(change='focus', current=dict(name='1', output='DP-1'))))
        assert proc.stdout.readline() == b'"1" on "DP-1"\n'
        elapsed = (cpu() - start) / 100000
        memory = next(int(s.split()[1]) for s in (root/'smaps_rollup').read_text().splitlines()
                      if s.startswith('Anonymous:'))
        return elapsed, memory
  body = json.dumps(tree).encode()
  packet = struct.pack('=6sII', b'i3-ipc', len(body), 4) + body
  with subprocess.Popen([binary, 'serve'], env=env, stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE) as proc:
    root = Path(f'/proc/{proc.pid}')
    def cpu():
      return sum(int(p.read_text().split()[0]) for p in root.glob('task/*/schedstat'))

    def send(op, seq):
      msg = dict(module='i3-layout', op=op, generation=1, data=dict(id=seq))
      proc.stdin.write(json.dumps(msg).encode() + b'\n')
      proc.stdin.flush()

    assert json.loads(proc.stdout.readline())['event'] == 'ready'
    send('start', 0)
    for i in range(110):
      if i == 10:
        start = cpu()
      send('request', i+1)
      with server.accept()[0] as peer:
        assert peer.recv(14, socket.MSG_WAITALL) == struct.pack('=6sII', b'i3-ipc', 0, 4)
        peer.sendall(packet)
      result = json.loads(proc.stdout.readline())['data']
      assert json.loads(result['text']) == dict(id=str(count), layout='tabbed')
    elapsed = (cpu() - start) / 100000
    memory = next(int(s.split()[1]) for s in (root/'smaps_rollup').read_text().splitlines()
                  if s.startswith('Anonymous:'))
    return elapsed, memory


with tempfile.TemporaryDirectory() as tmp, socket.socket(socket.AF_UNIX) as server:
  server.bind(tmp + '/i3')
  server.listen()
  server.settimeout(5)
  for size, workspace in [(8, False), (100, False), (8, True), (100, True)]:
    results = {b: [] for b in sys.argv[1:]}
    for i in range(7):
      for binary in list(results)[::1 if i % 2 == 0 else -1]:
        results[binary].append(measure(binary, server, size, workspace))
    for binary, samples in results.items():
      print('workspace' if workspace else 'layout', size, binary, 'CPU us, anonymous KiB',
            list(map(median, zip(*samples))))
