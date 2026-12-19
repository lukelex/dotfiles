"""Local package inventory and explicit Arch repository update checks."""
import shutil
from desktop_page import command, serve


def handle(action, args):
  installed = command('pacman', '-Q').splitlines()
  updates = None
  if action == 'check':
    updates = command('checkupdates', timeout=100, ok=(0, 2)).splitlines()
  return {'installed': installed, 'updates': updates, 'canCheck': bool(shutil.which('checkupdates')),
    'canUpgrade': all(shutil.which(tool) for tool in ('kitty', 'sudo', 'pacman'))}


if __name__ == '__main__':
  serve(handle)
