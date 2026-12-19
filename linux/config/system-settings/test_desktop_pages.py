import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import default_apps
import startup_apps
import user_environment
import updates


class DesktopPages(unittest.TestCase):
  def test_package_inventory_does_not_check_network_on_open(self):
    with patch.object(updates, 'command', return_value='linux 6.12') as run:
      self.assertIsNone(updates.handle('read', {})['updates'])
      run.assert_called_once_with('pacman', '-Q')
      run.return_value = ''
      self.assertEqual(updates.handle('check', {})['updates'], [])
      run.assert_called_with('checkupdates', timeout=100, ok=(0, 2))

  def test_environment_rejects_injection_and_stale_updates(self):
    with patch.object(user_environment, 'FILE', self.config / 'test.conf'):
      args = {'name': 'EDITOR', 'value': 'my editor', 'previous': None}
      user_environment.handle('save', args)
      for previous, value in [(None, 'new'), ('my editor', 'a\nB=b'), ('my editor', '$HOME')]:
        with self.assertRaises(ValueError):
          user_environment.handle('save', dict(args, previous=previous, value=value))
      self.assertEqual(user_environment.FILE.read_text(), 'EDITOR="my editor"\n')

  def setUp(self):
    directory = tempfile.TemporaryDirectory()
    self.addCleanup(directory.cleanup)
    self.config = Path(directory.name)

  def test_mime_changes_preserve_links_and_other_sections(self):
    target = self.config / 'dotfiles'
    target.write_text('[Default Applications]\ntext/plain=old.desktop\nimage/png=image.desktop\n'
      '[Added Associations]\ntext/plain=other.desktop;\n')
    link = self.config / 'mimeapps.list'
    link.symlink_to(target)
    with patch.object(default_apps, 'CONFIG', self.config):
      default_apps.set_default(['text/plain'], 'new.desktop')
    self.assertTrue(link.is_symlink())
    self.assertEqual(target.read_text(), '[Default Applications]\ntext/plain=new.desktop;\n'
      'image/png=image.desktop\n[Added Associations]\ntext/plain=other.desktop;\n')

  def test_login_entries_are_opt_out_and_never_launch_apps(self):
    with patch.object(startup_apps, 'DISABLED', self.config), patch.object(startup_apps, 'command', return_value=''):
      for enabled in (False, True):
        result = startup_apps.handle('app', {'key': 'dropbox', 'enabled': enabled})
        self.assertEqual(next(row for row in result['apps'] if row['key'] == 'dropbox')['enabled'], enabled)
      with self.assertRaises(ValueError):
        startup_apps.handle('app', {'key': '../other', 'enabled': False})
