import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import default_apps
import startup_apps


class DesktopPages(unittest.TestCase):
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
