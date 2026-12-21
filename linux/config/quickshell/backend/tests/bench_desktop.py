"""Run with the path to qs-backend; qs-desktop must be alongside it."""
import json
from pathlib import Path
import sys
import tempfile

from action_bench import bench


def exercise(binary, home):
  absent = 'unix:path=' + str(home / 'absent')
  env = dict(HOME=str(home), PATH=str(home), XDG_RUNTIME_DIR=str(home),
             DBUS_SESSION_BUS_ADDRESS=absent, DBUS_SYSTEM_BUS_ADDRESS=absent,
             GSETTINGS_BACKEND='memory', XDG_SESSION_TYPE='x11',
             DOTFILES_PREFERENCES=str(Path(__file__).resolve().parents[3] /
                                      'system-settings/preferences.json'))
  for name, body in {
      'fc-list': 'echo Example',
      'pacman': 'echo "linux 6.12"',
      'checkupdates': 'echo "linux 6.12 -> 6.13"',
      'systemctl': 'echo disabled; exit 1',
      'xwallpaper': 'test "$1" = --zoom && test -f "$2"',
      'awww': 'test "$1" = img && test -f "$2"',
  }.items():
    path = home / name
    path.write_text('#!/bin/sh\n' + body + '\n')
    path.chmod(0o700)

  def desktop(page, action, payload=None):
    return bench(binary, env, ['desktop', page, action], payload=payload,
                 cli=[binary.with_name('qs-desktop'), page, action])

  assert json.loads(desktop('appearance', 'read'))['mode'] == 'dark'
  assert json.loads(desktop('appearance', 'mode', {'mode': 'light'}))['mode'] == 'light'
  assert desktop('theme', 'toggle') == ''
  assert (home / '.local/state/dotfiles/color-scheme').read_text() == 'light\n'
  assert json.loads(desktop('updates', 'read'))['updates'] is None
  assert json.loads(desktop('updates', 'check'))['updates']['packages'] == ['linux 6.12 -> 6.13']
  picture = home / 'test image.png'
  picture.write_bytes(b'fixture')
  for session in ('x11', 'wayland'):
    env['XDG_SESSION_TYPE'] = session
    print(session)
    assert bench(binary, env, ['wallpaper', 'choose', str(picture)]).strip() == str(picture)
    assert (home / 'wallpaper.png').read_bytes() == picture.read_bytes()


if __name__ == '__main__':
  with tempfile.TemporaryDirectory() as tmp:
    exercise(Path(sys.argv[1]).resolve(), Path(tmp))
