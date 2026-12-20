"""Exercise successful HTTPS samples and CA removal in private mount/network namespaces."""
import ctypes
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading
import time

from network import isolate


class Probe(BaseHTTPRequestHandler):
  protocol_version = 'HTTP/1.1'

  def do_GET(self):
    assert not self.connection.session_reused and not hasattr(self, 'served')
    self.served = True
    self.send_response(200)
    self.send_header('Content-Length', '2')
    self.end_headers()
    self.wfile.write(b'ok')

  def log_message(self, *args):
    pass


def measure(binary, env, root, bundle, original, trusted):
  state = root/'state'
  log = state/'monitor.jsonl'
  log.unlink(missing_ok=True)
  bundle.write_bytes(trusted)
  refused = 'https://example.com:1/'
  cmd = [binary, '--state-dir', state, '--https-target', 'https://example.com/a',
         '--https-target', refused, '--https-target', 'https://example.com/b']
  with subprocess.Popen(cmd, env=env, stdout=subprocess.DEVNULL) as proc:
    try:
      deadline = time.monotonic() + 37
      def records(count):
        while time.monotonic() < deadline:
          assert proc.poll() is None
          if log.exists():
            lines = log.read_bytes().split(b'\n')[:-1]
            if len(lines) >= count:
              return [json.loads(line) for line in lines]
          time.sleep(.05)
        raise TimeoutError('missing network sample')

      initial = records(5)
      assert initial[0]['probes']['https']['ok'], initial[0]
      targets = initial[2]['probes']
      assert targets.pop(refused)['exit_code'] == 7
      assert len(targets) == 2 and all(p['ok'] and 'version=1.1' in p['output'] for p in targets.values())
      p = Path('/proc', str(proc.pid))
      clock = ctypes.c_int()
      assert ctypes.CDLL(None).clock_getcpuclockid(proc.pid, ctypes.byref(clock)) == 0
      def cpu():
        return time.clock_gettime_ns(clock.value) / 1e6
      start = cpu()
      warm = records(7)
      assert all(row['kind']=='sample' and row['probes']['https']['ok'] for row in warm[5:7])
      mem = {s.split(':')[0]: int(s.split()[1]) for s in (p/'smaps_rollup').read_text().splitlines()[1:]}
      print(binary, 'warm CPU ms/sample', (cpu()-start)/2, 'PSS KiB', mem['Pss'],
            'private KiB', mem['Private_Clean']+mem['Private_Dirty'], flush=True)
      bundle.write_bytes(original)
      failed = records(9)
      assert failed[7]['probes']['https']['exit_code']==60 and failed[8]['after']['https'] is False
      bundle.write_bytes(trusted)
      recovered = records(11)
      assert recovered[9]['probes']['https']['ok'] and recovered[10]['after']['https'] is True
      # The bind-mounted hosts file is private. Change its address within
      # libcurl's default 60s DNS cache lifetime, without touching the CA file.
      hosts = root/'hosts'
      previous = hosts.read_bytes()
      try:
        hosts.write_text('127.0.0.1 localhost\n127.0.0.2 example.com\n')
        moved = records(13)
        assert moved[11]['probes']['https']['exit_code']==7 and moved[12]['after']['https'] is False
      finally:
        hosts.write_bytes(previous)
    finally:
      proc.terminate()


with tempfile.TemporaryDirectory() as tmp:
  root = Path(tmp)
  env = isolate(root)
  key, cert = root/'key', root/'cert'
  subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1',
      '-subj','/CN=example.com','-addext','subjectAltName=DNS:example.com',
      '-keyout',key,'-out',cert],check=True,stderr=subprocess.PIPE)
  ca = Path(subprocess.check_output(['curl-config','--ca'],text=True).strip()).resolve(strict=True)
  original = ca.read_bytes()
  bundle = root/'bundle'
  bundle.write_bytes(original)
  subprocess.run(['mount','--bind',bundle,ca],check=True)
  context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
  context.load_cert_chain(cert,key)
  with ThreadingHTTPServer(('127.0.0.1',443), Probe) as server:
    server.socket = context.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
      for binary in sys.argv[1:]:
        measure(binary, env, root, bundle, original, original + b'\n' + cert.read_bytes())
    finally:
      server.shutdown()
