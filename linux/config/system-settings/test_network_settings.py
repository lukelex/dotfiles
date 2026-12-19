import unittest
from unittest.mock import patch

import network_settings as network


class ProxySettings(unittest.TestCase):
  def setUp(self):
    from gi.repository import Gio
    schema = Gio.SettingsSchemaSource.get_default().lookup('org.gnome.system.proxy', True)
    self.settings = Gio.Settings.new_full(schema, Gio.memory_settings_backend_new(), None)
    endpoints = {name: {'host': '', 'port': ''} for name in network.PROTOCOLS}
    endpoints['https'] = {'host': 'proxy.example', 'port': '8443'}
    self.args = {'mode': 'manual', 'previous': network.proxy_state(self.settings),
      'endpoints': endpoints, 'bypass': 'localhost, ::1'}

  def test_manual_then_disabled_retains_endpoints(self):
    network.save_proxy(self.settings, self.args)
    self.assertEqual(self.settings['mode'], 'manual')
    self.assertEqual(self.settings['ignore-hosts'], ['localhost', '::1'])
    network.save_proxy(self.settings, {'mode': 'none', 'previous': network.proxy_state(self.settings)})
    self.assertEqual(self.settings['mode'], 'none')
    self.assertEqual(self.settings.get_child('https')['port'], 8443)
    self.assertEqual(self.settings.get_child('https')['host'], 'proxy.example')

  def test_invalid_endpoint_leaves_all_protocols_untouched(self):
    for host, port in [('user:pass@example.org', 80), ('proxy', 65536), ('proxy', 0)]:
      self.args['endpoints']['ftp'] = {'host': host, 'port': port}
      with self.assertRaises(ValueError):
        network.save_proxy(self.settings, self.args)
      self.assertEqual(network.proxy_state(self.settings), self.args['previous'])

  def test_pac_validation_and_stale_mode(self):
    for url in ['file:///config', 'https://user:pass@example.org', 'https://example.org:99999']:
      with self.assertRaises(ValueError):
        network.save_proxy(self.settings, dict(self.args, mode='auto', url=url))
    network.save_proxy(self.settings, dict(self.args, mode='auto', url='https://example.org/config.pac'))
    with self.assertRaises(ValueError):
      network.save_proxy(self.settings, self.args)
    self.assertEqual(self.settings['mode'], 'auto')


class NetworkSettings(unittest.TestCase):
  @patch.object(network, 'command')
  def test_vpn_uses_activation_identity_and_rejects_replacements(self, run):
    row = dict(uuid='work', vpn=True, active=True, activation='/active/1', pending=False)
    with patch.object(network, 'profiles', return_value=[row]):
      for change in [{'activation': '/active/2'}, {'vpn': False}, {'pending': True}]:
        with self.assertRaises(ValueError), patch.object(network, 'profiles', return_value=[dict(row, **change)]):
          network.handle('vpn', row)
      run.assert_not_called()
      original = network.handle
      with patch.object(network, 'handle', return_value={}):
        original('vpn', row)
        self.assertEqual(run.call_args.args[-3:], ('down', 'apath', '/active/1'))
        row.update(active=False, activation='')
        original('vpn', row)
        self.assertEqual(run.call_args.args[-3:], ('up', 'uuid', 'work'))

  def setUp(self):
    self.family = {'version': 6, 'servers': '', 'ignore': False}
    self.profile = {'uuid': 'wired', 'active': True, 'families': [self.family]}
    self.args = {'uuid': 'wired', 'previous': self.family, 'servers': '2001:db8::1, 2001:db8:0::1', 'ignore': True}

  @patch.object(network, 'command')
  def test_only_edits_selected_family_without_reconnecting(self, run):
    network.save_dns(self.profile, self.args)
    run.assert_called_once_with('nmcli', 'connection', 'modify', 'uuid', 'wired',
      'ipv6.dns', '2001:db8::1', 'ipv6.ignore-auto-dns', 'yes')
    network.save_dns(self.profile, dict(self.args, servers='', ignore=False))
    self.assertEqual(run.call_args.args[-3:], ('', 'ipv6.ignore-auto-dns', 'no'))

  @patch.object(network, 'command')
  def test_stale_and_invalid_dns_never_write(self, run):
    with patch.object(network, 'profiles', return_value=[self.profile]):
      for change in [{'uuid': 'other'}, {'previous': dict(self.family, ignore=True)},
          *({'servers': value} for value in ['', '192.0.2.1', '::', 'ff02::1', 'invalid'])]:
        with self.assertRaises(ValueError):
          network.handle('dns', dict(self.args, **change))
    run.assert_not_called()
