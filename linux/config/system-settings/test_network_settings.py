import unittest
from unittest.mock import patch

import network_settings as network


class NetworkSettings(unittest.TestCase):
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
