import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import default_apps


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
