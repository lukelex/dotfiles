"""Arch package inventory, local transaction history and opt-in update checks."""
from datetime import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import sys
from desktop_page import command, serve
from settings import atomic_write

CACHE = Path(os.environ.get('XDG_CACHE_HOME') or Path.home() / '.cache') / 'system-settings'
TIMER = Path(__file__).resolve().with_name('quickshell-updates.timer')


def history(path=Path('/var/log/pacman.log')):
  try:
    with path.open('rb') as log:
      log.seek(max(0, os.fstat(log.fileno()).st_size - 256 * 1024))
      lines = log.read().decode(errors='replace').splitlines()
  except OSError:
    return []
  changes = []
  for line in reversed(lines):
    match = re.match(r'^\[([^]]+)\] \[ALPM\] ((?:upgraded|downgraded|installed|removed) .+)$', line)
    if match:
      changes.append(match[1][:16].replace('T', ' ') + ' · ' + match[2])
      if len(changes) == 30:
        break
  return changes


def check(source):
  CACHE.mkdir(parents=True, exist_ok=True)
  with (CACHE / (source + '.lock')).open('a') as lock:
    try:
      fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
      raise ValueError('A check is already running. Refresh in a moment.') from None
    if source == 'aur':
      output = command('yay', '-Qua', '--color', 'never', timeout=100)
    else:
      output = command('checkupdates', timeout=100, ok=(0, 2))
    result = {'time': datetime.now().strftime('%Y-%m-%d %H:%M'), 'packages': output.splitlines()}
    atomic_write(CACHE / (source + '.json'), json.dumps(result))
    return result


def cached(source):
  try:
    result = json.loads((CACHE / (source + '.json')).read_text())
    if (isinstance(result, dict) and isinstance(result.get('time'), str)
        and isinstance(result.get('packages'), list) and all(isinstance(line, str) for line in result['packages'])):
      return result
  except (OSError, ValueError):
    pass
  return None


def schedule():
  try:
    state = command('systemctl', '--user', 'is-enabled', TIMER.name, ok=(0, 1, 4))
    return state in ('enabled', 'enabled-runtime')
  except (OSError, ValueError):
    return None


def set_schedule(enabled):
  if enabled is True and shutil.which('checkupdates'):
    command('systemctl', '--user', 'link', str(TIMER.with_suffix('.service')))
    command('systemctl', '--user', 'enable', '--now', str(TIMER))
  elif enabled is False:
    command('systemctl', '--user', 'disable', '--now', TIMER.name)
  else:
    raise ValueError('Daily checks require pacman-contrib.')
  if schedule() is not enabled:
    raise ValueError('Could not confirm the timer state.')


def handle(action, args):
  installed = command('pacman', '-Q').splitlines()
  if action in ('check', 'aur'):
    check(action)
  elif action == 'schedule':
    set_schedule(args['enabled'])
  return {'installed': installed, 'updates': cached('check'), 'aur': cached('aur'), 'history': history(),
    'scheduled': schedule(), 'canCheck': bool(shutil.which('checkupdates')), 'canAur': bool(shutil.which('yay')),
    'terminal': bool(shutil.which('kitty')),
    'canUpgrade': all(shutil.which(tool) for tool in ('kitty', 'sudo', 'pacman'))}


if __name__ == '__main__':
  if sys.argv[1:] == ['scheduled']:
    count = len(check('check')['packages'])
    if count and shutil.which('notify-send'):
      command('notify-send', '-a', 'Updates', 'Repository updates available',
        f'{count} packages. Review them in System Settings → Updates.')
  else:
    serve(handle)
