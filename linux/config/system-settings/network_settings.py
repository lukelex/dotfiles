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
      'activation': connection.get_path() if connection else '',
      'pending': bool(connection and connection.get_state() != NM.ActiveConnectionState.ACTIVATED),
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


PROTOCOLS = ('http', 'https', 'socks', 'ftp')


def proxy_state(settings):
  endpoints = []
  for protocol in PROTOCOLS:
    child = settings.get_child(protocol)
    endpoints.append({'protocol': protocol, 'host': child['host'], 'port': child['port']})
  return {'mode': settings['mode'], 'writable': settings.is_writable('mode'),
    'endpoints': endpoints, 'bypass': ', '.join(settings['ignore-hosts']),
    'authenticated': settings.get_child('http')['use-authentication']}


def endpoint(host, port):
  host = host.strip()
  if not host:
    return '', 0
  try:
    ip_address(host)
  except ValueError:
    if len(host) > 253 or not all(re.fullmatch(r'[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?', label)
        for label in host.rstrip('.').split('.')):
      raise ValueError('Enter just a proxy hostname or IP address, without credentials.')
  if '%' in host or not re.fullmatch('[0-9]{1,5}', str(port)) or not 1 <= int(port) <= 65535:
    raise ValueError('Use an unscoped host and a port from 1 to 65535.')
  return host, int(port)


def save_proxy(settings, args):
  mode = args['mode']
  if mode not in ('auto', 'manual', 'none') or not settings.is_writable('mode'):
    raise ValueError('Proxy mode unavailable.')
  if args['previous'] != proxy_state(settings):
    raise ValueError('Proxy settings changed. Refresh before saving.')
  writes = []
  if mode == 'auto':
    url = urlsplit(args['url'])
    if (url.scheme not in ('http', 'https') or not url.hostname or url.username is not None
        or re.search(r'\s', args['url']) or url.port == 0):
      raise ValueError('Enter an HTTP or HTTPS configuration URL without credentials.')
    writes.append((None, 'autoconfig-url', args['url']))
  elif mode == 'manual':
    if settings.get_child('http')['use-authentication']:
      raise ValueError('Manage authenticated HTTP proxies in the native proxy settings.')
    endpoints = {key: endpoint(**args['endpoints'][key]) for key in PROTOCOLS}
    if not any(host for host, port in endpoints.values()):
      raise ValueError('Enter at least one proxy host and port.')
    for protocol, (host, port) in endpoints.items():
      writes.append((protocol, 'host', host))
      if host:
        writes.append((protocol, 'port', port))
    writes.append((None, 'ignore-hosts', [item.strip() for item in args['bypass'].split(',') if item.strip()]))
  # Children obtained after delay() share the parent's pending changes.
  settings.delay()
  try:
    for protocol, key, value in writes + [(None, 'mode', mode)]:
      target = settings.get_child(protocol) if protocol else settings
      if not target.is_writable(key):
        raise ValueError('A proxy setting is locked.')
      target[key] = value
    settings.apply()
  except Exception:
    settings.revert()
    raise


def handle(action, args):
  result = {'editor': bool(shutil.which('nm-connection-editor')), 'profiles': [], 'proxy': None}
  try:
    result['profiles'] = profiles()
  except (ValueError, OSError, ImportError):
    result['notice'] = 'NetworkManager profiles unavailable.'
  if action in ('dns', 'vpn'):
    row = next((row for row in result['profiles'] if row['uuid'] == args['uuid']), None)
    if not row:
      raise ValueError('Connection unavailable. Refresh and try again.')
    if action == 'vpn':
      if not row['vpn'] or row['pending'] or row['activation'] != args['activation']:
        raise ValueError('VPN state changed. Refresh before switching.')
      target = ('down', 'apath', row['activation']) if row['active'] else ('up', 'uuid', row['uuid'])
      command('nmcli', '--wait', '35', 'connection', *target, timeout=40)
      return handle('read', {})
    save_dns(row, args)
    return {**handle('read', {}), 'notice': 'DNS saved. Reconnect to use the new servers.'}
  from gi.repository import Gio
  schema = Gio.SettingsSchemaSource.get_default().lookup('org.gnome.system.proxy', True)
  if schema:
    settings = Gio.Settings.new_full(schema, None, None)
    if action == 'proxy':
      save_proxy(settings, args)
      Gio.Settings.sync()
      result['notice'] = 'Proxy settings saved.'
    result['proxy'] = proxy_state(settings)
  elif action == 'proxy':
    raise ValueError('GNOME proxy settings unavailable.')
  return result


if __name__ == '__main__':
  serve(handle)
