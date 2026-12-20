import tempfile
import os
import shutil
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

import appearance
import default_apps
import date_time
import startup_apps
import user_environment
import updates


class DesktopPages(unittest.TestCase):
  def test_session_variables_are_opt_in_and_never_evaluated(self):
    path = self.config / 'environment.d/90-quickshell.conf'
    linux = Path(__file__).resolve().parents[2]
    with patch.object(user_environment, 'FILE', path):
      user_environment.handle('save', {'name': 'ONLY_SERVICE', 'value': 'hidden', 'previous': None})
      literal = 'blue = `echo unexpected`'
      user_environment.handle('save', {'name': 'SHARED_TEST', 'value': literal, 'previous': None, 'shared': True})
      with self.assertRaises(ValueError):
        user_environment.handle('remove', {'name': 'SHARED_TEST', 'previous': literal})
    env = dict(os.environ, XDG_CONFIG_HOME=str(self.config))
    for shell in ('bash', 'zsh'):
      if shutil.which(shell):
        output = subprocess.check_output([shell, '-c',
          'source "$1"\nprintf "%s/%s" "$ONLY_SERVICE" "$SHARED_TEST"', 'test',
          linux / 'config/session-environment.sh'], env=env, text=True)
        self.assertEqual(output, '/' + literal)
    if shutil.which('lua'):
      script = (linux / 'config/hypr/hyprland.lua').read_text()
      body = script[script.index('local environment ='):script.index('hl.monitor({')]
      stub = 'local config = os.getenv("XDG_CONFIG_HOME")\nhl = {env = function(k,v) print(k .. "=" .. v) end}\n'
      self.assertEqual(subprocess.check_output(['lua', '-'], input=stub + body, env=env, text=True),
        'SHARED_TEST=' + literal + '\n')

  def test_appearance_survives_theme_changes_without_replacing_other_settings(self):
    path = self.config / 'gtk-3.0/settings.ini'
    path.parent.mkdir()
    path.write_text('[Settings]\ngtk-icon-theme-name=old\ngtk-enable-animations=false\n')
    with patch.object(appearance, 'CONFIG', self.config):
      for mode in ('dark', 'light'):
        appearance.sync({'font-name': 'Example Sans 11', 'icon-theme': 'Example'}, mode)
    self.assertIn('gtk-enable-animations=false', path.read_text())
    self.assertIn('gtk-theme-name=Colloid-Teal-Light', path.read_text())
    self.assertEqual(path.read_text().count('gtk-icon-theme-name=Example'), 1)
    for version in (5, 6):
      qt = (self.config / f'qt{version}ct/qt{version}ct.conf').read_text()
      self.assertIn('icon_theme=Example', qt)
      self.assertIn('Example Sans,11', qt)

  @patch.object(date_time, 'command')
  def test_clock_readback_distinguishes_enabled_from_synchronized(self, run):
    run.side_effect = ['UTC\nEurope/Berlin', 'C\nC.utf8', '', 'Timezone=UTC\nNTP=yes\nCanNTP=yes\nNTPSynchronized=no',
      'System Locale: LANG=C.utf8']
    result = date_time.handle('ntp', {'value': True})
    self.assertTrue(result['ntp'])
    self.assertFalse(result['synced'])
    self.assertEqual(result['locale'], 'C.utf8')
    self.assertEqual(run.call_args_list[2].args, ('timedatectl', 'set-ntp', 'true'))

  @patch.object(date_time, 'command')
  def test_invalid_clock_changes_never_request_authorization(self, run):
    for action, value in [('zone', 'Unknown'), ('locale', 'LANG=C'), ('ntp', 'false')]:
      run.side_effect = ['UTC', 'C']
      with self.assertRaises(ValueError):
        date_time.handle(action, {'value': value})
    self.assertFalse(any(call.args[1].startswith('set-') for call in run.call_args_list))

  @patch.object(startup_apps, 'command')
  def test_service_toggle_requires_a_current_unit_and_does_not_start_it(self, run):
    run.return_value = 'example.service disabled enabled\nexample@.service disabled disabled'
    for name in ['other.service', 'example@.service']:
      with self.assertRaises(ValueError):
        startup_apps.handle('service', {'key': name, 'enabled': True})
    run.side_effect = [run.return_value, '', 'example.service enabled enabled']
    result = startup_apps.handle('service', {'key': 'example.service', 'enabled': True})
    self.assertEqual([call.args for call in run.call_args_list if call.args[2] != 'list-unit-files'],
      [('systemctl', '--user', 'enable', '--', 'example.service')])
    self.assertTrue(result['services'][0]['enabled'])

  def test_package_inventory_does_not_check_network_on_open(self):
    with patch.object(updates, 'CACHE', self.config), patch.object(updates, 'schedule', return_value=False), \
        patch.object(updates, 'command', return_value='linux 6.12') as run:
      self.assertIsNone(updates.handle('read', {})['updates'])
      run.assert_called_once_with('pacman', '-Q')
      run.return_value = ''
      self.assertEqual(updates.handle('check', {})['updates']['packages'], [])
      run.assert_called_with('checkupdates', timeout=100, ok=(0, 2))
      run.return_value = 'example 1 -> 2'
      result = updates.handle('aur', {})
      run.assert_called_with('yay', '-Qua', '--color', 'never', timeout=100)
      self.assertEqual(result['aur']['packages'], ['example 1 -> 2'])
      self.assertEqual(result['updates']['packages'], [])
      run.side_effect = ValueError('offline')
      with self.assertRaises(ValueError):
        updates.check('aur')
      self.assertEqual(updates.cached('aur'), result['aur'])

  def test_update_schedule_is_user_only_and_checks_readback(self):
    with patch.object(updates, 'command') as run, patch.object(updates.shutil, 'which', return_value='checkupdates'):
      run.return_value = 'enabled'
      updates.set_schedule(True)
      self.assertEqual(run.call_args_list[1].args, ('systemctl', '--user', 'enable', '--now', str(updates.TIMER)))
      with self.assertRaises(ValueError):
        updates.set_schedule(False)
      self.assertEqual(run.call_args_list[-2].args, ('systemctl', '--user', 'disable', '--now', updates.TIMER.name))

  def test_history_only_shows_package_changes_newest_first(self):
    log = self.config / 'pacman.log'
    log.write_text('[2026-01-10T08:00:00] [ALPM] upgraded linux (1 -> 2)\n'
      '[2026-01-10T08:01:00] [PACMAN] Running arbitrary arguments\n'
      '[2026-01-10T08:02:00] [ALPM] removed example (3)\n')
    self.assertEqual(updates.history(log), ['2026-01-10 08:02 · removed example (3)',
      '2026-01-10 08:00 · upgraded linux (1 -> 2)'])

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
