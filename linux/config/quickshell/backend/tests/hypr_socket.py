"""Private Hyprland control socket for backend fixtures."""
from contextlib import contextmanager
from pathlib import Path
import socket
import threading


@contextmanager
def compositor(root, respond, signature='fixture'):
  directory = Path(root)/'hypr'/signature
  directory.mkdir(parents=True)
  stop = threading.Event()
  failures = []
  with socket.socket(socket.AF_UNIX) as server:
    server.bind(str(directory/'.socket.sock'))
    server.listen()
    server.settimeout(.1)

    def serve():
      while not stop.is_set():
        try:
          conn, _ = server.accept()
        except TimeoutError:
          continue
        with conn:
          conn.settimeout(2)
          try:
            request = conn.recv(65536).decode()
            reply = respond(request)
            if reply is None:  # Hold the picker query until its supervisor exits.
              stop.wait(5)
            else:
              conn.sendall(reply.encode())
          except (ConnectionError, TimeoutError):
            pass
          except Exception as error:
            failures.append(error)
            return

    thread = threading.Thread(target=serve)
    thread.start()
    try:
      yield
    finally:
      stop.set()
      thread.join()
    if failures:
      raise failures[0]


def empty_desktop(request):
  if request.startswith('/keyword input:'):
    return 'ok'
  return {'j/monitors all': '[]', 'j/monitors': '[]', 'j/version': '{}'}[request]


if __name__ == '__main__':
  # Node's synchronous command fixtures need the server in another process.
  import os
  import subprocess
  import sys

  root = Path(os.environ['XDG_RUNTIME_DIR'])
  def respond(request):
    if request == 'j/monitors':
      return os.environ['FIXTURE_MONITORS']
    assert request.startswith('/keyword input:'), request
    with (root/'commands').open('a') as log:
      print(*request.split(), sep='\n', file=log)
    return 'ok'

  with compositor(root, respond):
    os.environ['HYPRLAND_INSTANCE_SIGNATURE'] = 'fixture'
    result = subprocess.run(sys.argv[1:], timeout=10)
  sys.exit(result.returncode)
