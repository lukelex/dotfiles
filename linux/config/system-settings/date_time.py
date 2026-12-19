"""Read back system time and locale changes through systemd."""
from desktop_page import command, serve


def handle(action, args):
  zones = command('timedatectl', 'list-timezones', '--no-pager').splitlines()
  locales = command('locale', '-a').splitlines()
  if action == 'zone' and args['value'] in zones:
    command('timedatectl', 'set-timezone', args['value'], timeout=50)
  elif action == 'locale' and args['value'] in locales:
    command('localectl', 'set-locale', 'LANG=' + args['value'], timeout=50)
  elif action == 'ntp' and type(args['value']) is bool:
    command('timedatectl', 'set-ntp', 'true' if args['value'] else 'false', timeout=50)
  elif action != 'read':
    raise ValueError('Choose an available system value.')
  status = dict(line.split('=', 1) for line in command('timedatectl', 'show').splitlines() if '=' in line)
  language = next((line.split('LANG=', 1)[1].split()[0] for line in
    command('localectl', 'status', '--no-pager').splitlines() if 'LANG=' in line), '')
  return {'zones': zones, 'locales': locales, 'locale': language,
    'zone': status.get('Timezone', ''), 'ntp': status.get('NTP') == 'yes',
    'canNtp': status.get('CanNTP') == 'yes', 'synced': status.get('NTPSynchronized') == 'yes'}


if __name__ == '__main__':
  serve(handle)
