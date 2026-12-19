"""Manage literal variables for systemd user services in one dedicated drop-in."""
import re
from desktop_page import CONFIG, serve
from settings import atomic_write

FILE = CONFIG / 'environment.d/90-quickshell.conf'


def validate(name, value):
  if not re.fullmatch('[A-Za-z_][A-Za-z_0-9]*', name):
    raise ValueError('Use a variable name starting with a letter or underscore.')
  if re.search('PASSWORD|SECRET|TOKEN|PRIVATE_KEY|API_KEY', name, re.I):
    raise ValueError('Use 1Password for credentials.')
  if not value.isprintable() or any(c in value for c in '"\\$'):
    raise ValueError('Enter a literal value without double quotes, backslashes or dollar signs.')


def handle(action, args):
  values = {}
  if FILE.is_symlink():
    raise ValueError('Cannot manage a linked drop-in.')
  if FILE.exists():
    for line in FILE.read_text().splitlines():
      match = re.fullmatch('([^=]+)="(.*)"', line)
      if not match or match[1] in values:
        raise ValueError('Unexpected drop-in format. Review ' + str(FILE))
      validate(*match.groups())
      values[match[1]] = match[2]
  if action in ('save', 'remove'):
    name = args['name']
    if values.get(name) != args['previous']:
      raise ValueError('Variable changed. Refresh before editing.')
    if action == 'remove':
      del values[name]
    else:
      validate(name, args['value'])
      values[name] = args['value']
    atomic_write(FILE, ''.join(f'{key}="{values[key]}"\n' for key in sorted(values)))
  return {'variables': [{'name': key, 'value': values[key]} for key in sorted(values)],
    'notice': '' if action == 'read' else 'Saved for the next user manager start.'}


if __name__ == '__main__':
  serve(handle)
