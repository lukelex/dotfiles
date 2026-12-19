"""Manage optional dotfiles login entries and enabled user services."""
import os
import shutil
from desktop_page import CONFIG, command, serve

DISABLED = CONFIG / 'system-settings/startup-disabled'
APPS = {'nm-applet': 'NetworkManager applet', '1password': '1Password', 'dropbox': 'Dropbox',
  'playerctld': 'Media player controls', 'seadrive-gui': 'SeaDrive'}
if os.environ.get('XDG_SESSION_TYPE') == 'x11':
  APPS.update(flameshot='Flameshot', greenclip='Greenclip')


def handle(action, args):
  notice = ''
  if action == 'app':
    key = args['key']
    if key not in APPS:
      raise ValueError('Unknown login application.')
    if args['enabled']:
      (DISABLED / key).unlink(missing_ok=True)
    else:
      DISABLED.mkdir(parents=True, exist_ok=True)
      (DISABLED / key).touch(exist_ok=False)
    notice = 'Saved for the next login.'
  services = []
  try:
    units = command('systemctl', '--user', 'list-unit-files', '--type=service',
      '--state=enabled,disabled', '--no-legend', '--no-pager')
  except (ValueError, OSError):
    units = ''
    notice += ' User services unavailable.'
  for line in units.splitlines():
    name, state, *_ = line.split()
    if not name.endswith('.service') or name.endswith('@.service') or state not in ('enabled', 'disabled'):
      continue
    services.append({'key': name, 'label': name, 'enabled': state == 'enabled', 'available': True})
  if action == 'service':
    if not any(row['key'] == args['key'] for row in services):
      raise ValueError('Service no longer available.')
    command('systemctl', '--user', 'enable' if args['enabled'] else 'disable', '--', args['key'])
    return {**handle('read', {}), 'notice': 'Startup policy saved. Running services are unchanged.'}
  return {'apps': [{'key': key, 'label': label, 'available': bool(shutil.which(key)),
    'enabled': not (DISABLED / key).exists()} for key, label in APPS.items()],
    'services': services, 'notice': notice}


if __name__ == '__main__':
  serve(handle)
