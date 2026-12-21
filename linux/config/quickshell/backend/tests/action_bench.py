"""Measure the same fixture via a fresh CLI and a warm resident backend."""
import json
import os
import select
import statistics
import subprocess
import time


def bench(binary, env, args, runs=11, payload=None, cli=None, prepare=None):
  cli = cli or [binary, *args]
  payload = {} if payload is None else payload
  times = [[], []]
  with subprocess.Popen([binary, 'serve'], env=env, stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE, bufsize=0) as child:
    pending = bytearray()

    def frame():
      while b'\n' not in pending:
        if not select.select([child.stdout], [], [], 65)[0]:
          raise TimeoutError(args[:2])
        chunk = os.read(child.stdout.fileno(), 65536)
        if not chunk:
          raise RuntimeError('Backend exited')
        pending.extend(chunk)
      end = pending.index(b'\n')
      value = json.loads(pending[:end])
      del pending[:end+1]
      return value

    assert frame()['actions']
    for generation in range(1, runs + 2):
      if prepare:
        prepare()
      start = time.perf_counter_ns()
      subprocess.run(cli, env=env, input=json.dumps(payload).encode() + b'\n',
                     capture_output=True, check=True, timeout=65)
      cli_end = time.perf_counter_ns()
      if prepare:
        prepare()
      mid = time.perf_counter_ns()
      request = dict(module='action', generation=generation, op='start',
                     data=dict(args=args, payload=payload))
      child.stdin.write(json.dumps(request).encode() + b'\n')
      reply = frame()
      end = time.perf_counter_ns()
      assert reply['generation'] == generation and reply['event'] == 'data', reply
      result = reply['data']
      assert result['code'] == 0, result['error']
      assert frame()['event'] == 'stopped'
      if generation > 1:
        times[0].append((cli_end - start) / 1e6)
        times[1].append((end - mid) / 1e6)
    child.stdin.close()
    assert child.wait(timeout=5) == 0
  print(' '.join(args[:3]), 'median ms (CLI, resident):',
        *(round(statistics.median(samples), 3) for samples in times))
  return result['text']
