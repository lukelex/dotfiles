"""Inspect active DNS and manage automatic proxy configuration for GNOME apps."""
import shutil
from urllib.parse import urlsplit
from desktop_page import command, serve


def handle(action, args):
  result = {'editor': bool(shutil.which('nm-connection-editor')), 'dns': [], 'proxy': None}
  try:
    result['dns'] = command('nmcli', '-g', 'IP4.DNS,IP6.DNS', '--escape', 'no', 'device', 'show').splitlines()
  except (ValueError, OSError):
    result['notice'] = 'NetworkManager DNS information unavailable.'
  from gi.repository import Gio
  schema = Gio.SettingsSchemaSource.get_default().lookup('org.gnome.system.proxy', True)
  if schema:
    settings = Gio.Settings.new_full(schema, None, None)
    writable = all(settings.is_writable(key) for key in ('mode', 'autoconfig-url'))
    if action == 'proxy':
      if not writable or args['mode'] not in ('none', 'auto'):
        raise ValueError('Proxy setting unavailable.')
      settings.delay()
      if args['mode'] == 'auto':
        url = urlsplit(args['url'])
        if url.scheme not in ('http', 'https') or not url.hostname or url.username is not None:
          raise ValueError('Enter an HTTP or HTTPS configuration URL without credentials.')
        settings['autoconfig-url'] = args['url']
      settings['mode'] = args['mode']
      settings.apply()
      Gio.Settings.sync()
    result['proxy'] = {'mode': settings['mode'], 'writable': writable}
  return result


if __name__ == '__main__':
  serve(handle)
