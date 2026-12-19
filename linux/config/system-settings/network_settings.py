"""NetworkManager profiles and GNOME application proxy settings."""
from ipaddress import ip_address
import re
import shutil
from urllib.parse import urlsplit
from desktop_page import command, serve


def profiles():
  import gi
  gi.require_version('NM', '1.0')
  from gi.repository import NM
  client = NM.Client.new(None)
  if not client.get_nm_running():
    raise ValueError('NetworkManager is not running.')
  active = {item.get_uuid(): item for item in client.get_active_connections()}
  rows = []
  for profile in client.get_connections():
    kind = profile.get_connection_type()
    if kind not in ('802-3-ethernet', '802-11-wireless', 'vpn', 'wireguard'):
      continue
    uuid = profile.get_uuid()
    connection = active.get(uuid)
    row = {'name': profile.get_id(), 'uuid': uuid, 'active': connection is not None,
      'vpn': kind in ('vpn', 'wireguard'), 'families': [], 'dns': []}
    for version, config in [(4, profile.get_setting_ip4_config()), (6, profile.get_setting_ip6_config())]:
      if connection:
        live = connection.get_ip4_config() if version == 4 else connection.get_ip6_config()
        if live:
          row['dns'].extend(live.get_nameservers() or [])
      if config and config.get_method() in ('auto', 'manual', 'dhcp'):
        row['families'].append({'version': version, 'ignore': config.get_ignore_auto_dns(),
          'servers': ', '.join(config.get_dns(i) for i in range(config.get_num_dns()))})
    if row['vpn'] or connection:
      rows.append(row)
  return sorted(rows, key=lambda row: (not row['active'], row['name'].casefold()))


def save_dns(row, args):
  current = args['previous']
  if not row['active'] or current not in row['families']:
    raise ValueError('DNS settings changed. Refresh and try again.')
  version = current['version']
  servers = []
  for token in re.split(r'[\s,]+', args['servers'].strip()):
    if not token:
      continue
    try:
      address = ip_address(token)
    except ValueError:
      raise ValueError(f'Enter valid IPv{version} addresses separated by commas.') from None
    if address.version != version or '%' in token or address.is_unspecified or address.is_multicast:
      raise ValueError(f'Choose an IPv{version} unicast DNS server.')
    if str(address) not in servers:
      servers.append(str(address))
  if type(args['ignore']) is not bool or (args['ignore'] and not servers):
    raise ValueError('Enter a server or allow automatic DNS.')
  prefix = f'ipv{version}.'
  command('nmcli', 'connection', 'modify', 'uuid', row['uuid'], prefix + 'dns',
    ','.join(servers), prefix + 'ignore-auto-dns', 'yes' if args['ignore'] else 'no')


def handle(action, args):
  result = {'editor': bool(shutil.which('nm-connection-editor')), 'profiles': [], 'proxy': None}
  try:
    result['profiles'] = profiles()
  except (ValueError, OSError, ImportError):
    result['notice'] = 'NetworkManager profiles unavailable.'
  if action == 'dns':
    row = next((row for row in result['profiles'] if row['uuid'] == args['uuid']), None)
    if not row:
      raise ValueError('Connection unavailable. Refresh and try again.')
    save_dns(row, args)
    return {**handle('read', {}), 'notice': 'DNS saved. Reconnect to use the new servers.'}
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
