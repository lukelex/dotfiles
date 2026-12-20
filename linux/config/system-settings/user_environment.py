"""Manage literal variables for systemd user services in one dedicated drop-in."""
import re
from desktop_page import CONFIG, serve
from settings import atomic_write

FILE = CONFIG / 'environment.d/90-quickshell.conf'
DESKTOP = '# Desktop and interactive shells'


def validate(name, value):
  if not re.fullmatch('[A-Za-z_][A-Za-z_0-9]*', name):
    raise ValueError('Use a variable name starting with a letter or underscore.')
  if re.search('PASSWORD|SECRET|TOKEN|PRIVATE_KEY|API_KEY', name, re.I):
    raise ValueError('Use 1Password for credentials.')
  if not value.isprintable() or any(c in value for c in '"\\$'):
    raise ValueError('Enter a literal value without double quotes, backslashes or dollar signs.')


def handle(action, args):
  values = {}
  desktop = set()
  shared = False
  if FILE.is_symlink():
    raise ValueError('Cannot manage a linked drop-in.')
  if FILE.exists():
    for line in FILE.read_text().splitlines():
      if line == DESKTOP and not shared:
        shared = True
        continue
      match = re.fullmatch('([^=]+)="(.*)"', line)
      if not match or match[1] in values:
        raise ValueError('Unexpected drop-in format. Review ' + str(FILE))
      validate(*match.groups())
      values[match[1]] = match[2]
      if shared:
        desktop.add(match[1])
  if action in ('save', 'remove'):
    name = args['name']
    if values.get(name) != args['previous'] or (name in desktop) != args.get('wasShared', False):
      raise ValueError('Variable changed. Refresh before editing.')
    desktop.discard(name)
    if action == 'remove':
      del values[name]
    else:
      validate(name, args['value'])
      if args.get('shared'):
        if not re.fullmatch('[A-Z][A-Z0-9_]*', name) or name in (
            'HOME', 'SHELL', 'IFS', 'PWD', 'UID', 'EUID', 'ZDOTDIR', 'XDG_CONFIG_HOME',
            'DISPLAY', 'WAYLAND_DISPLAY', 'XDG_RUNTIME_DIR', 'XDG_SESSION_TYPE', 'XDG_CURRENT_DESKTOP'):
          raise ValueError('Use an uppercase, non-session variable for desktop apps.')
        desktop.add(name)
      values[name] = args['value']
    lines = [f'{key}="{values[key]}"' for key in sorted(values.keys() - desktop)]
    if desktop:
      lines.append(DESKTOP)
      lines.extend(f'{key}="{values[key]}"' for key in sorted(desktop))
    atomic_write(FILE, ''.join(line + '\n' for line in lines))
  return {'variables': [{'name': key, 'value': values[key], 'shared': key in desktop} for key in sorted(values)],
    'notice': '' if action == 'read' else 'Saved. Start a new session to pick up changes.'}


if __name__ == '__main__':
  serve(handle)
