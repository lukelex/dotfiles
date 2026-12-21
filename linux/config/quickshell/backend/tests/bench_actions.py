"""Private focus and speaker fixtures. Pass --bench for paired timings."""
import json
from pathlib import Path
import select
import subprocess
import sys
import tempfile

from action_bench import bench
from hypr_socket import compositor


def exercise(binary, root):
  env = dict(PATH=str(root), HOME=str(root), XDG_RUNTIME_DIR=str(root),
             HYPRLAND_INSTANCE_SIGNATURE='fixture', DBUS_SESSION_BUS_ADDRESS='unix:path=/nonexistent')
  player = root/'pacat'
  player.write_text('''#!/bin/sh
case "$3" in
  --device=blocked) echo started; exec /usr/bin/sleep 30;;
  --device=fixture) /usr/bin/cat > "$HOME/audio";;
  *) exit 1;;
esac
''')
  player.chmod(0o755)
  focus = ['helper', 'focus', 'class', 'test.app']
  speaker = ['speaker-test', 'fixture', 'left']

  def respond(request):
    assert request == r'/dispatch focuswindow class:^(test\.app)$', request
    return 'ok'

  with compositor(root, respond):
    if '--bench' in sys.argv:
      bench(binary, env, focus)
      bench(binary, env, speaker)
    with subprocess.Popen([binary, 'serve'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          env=env, bufsize=0) as child:
      def send(generation, args=None):
        frame = dict(module='action', generation=generation, op='start' if args else 'stop',
                     data=dict(args=args))
        child.stdin.write(json.dumps(frame).encode() + b'\n')

      def receive():
        assert select.select([child.stdout], [], [], 5)[0]
        return json.loads(child.stdout.readline())

      assert receive()['actions']
      send(1, ['speaker-test', 'blocked', 'right'])
      send(2, focus)
      first = receive()
      assert first['generation'] == 2 and first['data']['code'] == 0, first
      assert receive()['event'] == 'stopped'
      send(1)
      cancelled = receive()
      assert cancelled['generation'] == 1 and cancelled['data']['code'] != 0
      assert receive()['event'] == 'stopped'
      send(2, focus)
      assert receive()['event'] == 'rejected'
      send(3, ['helper', 'unknown-action'])
      assert receive()['data']['code'] != 0
      assert receive()['event'] == 'stopped'
      send(4, speaker)
      assert receive()['data']['code'] == 0
      assert receive()['event'] == 'stopped'
      samples = (root/'audio').read_bytes()
      assert len(samples) == 96000 and any(samples[::4])
      assert not any(samples[2::4]) and not any(samples[3::4])
      child.stdin.close()
      assert child.wait(timeout=3) == 0


if __name__ == '__main__':
  with tempfile.TemporaryDirectory() as directory:
    exercise(Path(sys.argv[1]).resolve(), Path(directory))
