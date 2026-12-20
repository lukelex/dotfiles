"""Theme mode and desktop interface settings supported by installed schemas."""
from pathlib import Path
import os
import sys
from desktop_page import CONFIG, command, serve
from settings import atomic_write

STATE = CONFIG / 'system-settings/appearance.conf'
ACCENTS = {'blue': '3584e4', 'teal': '2190a4', 'green': '3a944a', 'yellow': 'c88800',
  'orange': 'ed5b00', 'red': 'e62d42', 'pink': 'd56199', 'purple': '9141ac', 'slate': '6f8396'}


def overrides():
  if not STATE.exists():
    return {}
  return dict(line.split('=', 1) for line in STATE.read_text().splitlines() if '=' in line)


def update_section(path, section, values):
  """Keep unrelated toolkit settings, comments and links intact."""
  if not values:
    return
  path = path.resolve()
  lines = path.read_text().splitlines() if path.exists() else []
  header = f'[{section}]'
  if header not in lines:
    lines.append(header)
  start = lines.index(header) + 1
  end = next((i for i in range(start, len(lines)) if lines[i].startswith('[')), len(lines))
  lines[start:end] = [line for line in lines[start:end] if line.partition('=')[0].strip() not in values]
  lines[start:start] = [f'{key}={value}' for key, value in values.items()]
  atomic_write(path, '\n'.join(lines) + '\n')


def sync(values, mode=None):
  gtk = {'font-name': 'gtk-font-name', 'icon-theme': 'gtk-icon-theme-name',
    'cursor-theme': 'gtk-cursor-theme-name', 'cursor-size': 'gtk-cursor-theme-size'}
  toolkit = {gtk[key]: value for key, value in values.items() if key in gtk}
  if mode:
    toolkit.update({'gtk-application-prefer-dark-theme': int(mode == 'dark'),
      'gtk-theme-name': 'Colloid-Teal-' + mode.title(),
      'gtk-icon-theme-name': values.get('icon-theme', 'Papirus-Dark')})
  for version in (3, 4):
    update_section(CONFIG / f'gtk-{version}.0/settings.ini', 'Settings', toolkit)
  for version in (5, 6):
    path = CONFIG / f'qt{version}ct/qt{version}ct.conf'
    if 'icon-theme' in values:
      update_section(path, 'Appearance', {'icon_theme': values['icon-theme']})
    if 'font-name' in values:
      family, size = values['font-name'].rsplit(' ', 1)
      update_section(path, 'Fonts', {'general': f'"{family},{size},-1,5,50,0,0,0,0,0"'})


def handle(action, args):
  if action == 'mode':
    if args['mode'] not in ('dark', 'light'):
      raise ValueError('Unknown theme.')
    command('u_theme', args['mode'])
  mode = command('u_theme', 'get')
  from gi.repository import Gio, GLib
  schema = Gio.SettingsSchemaSource.get_default().lookup('org.gnome.desktop.interface', True)
  if not schema:
    return {'mode': mode, 'choices': []}
  settings = Gio.Settings.new_full(schema, None, None)
  icons = [folder for base in [Path.home() / '.icons', Path(GLib.get_user_data_dir()) / 'icons',
    *(Path(path) / 'icons' for path in GLib.get_system_data_dirs())] if base.is_dir()
    for folder in base.iterdir() if folder.is_dir()]
  fonts = command('fc-list', ':', 'family').splitlines()
  choices = []
  for key, title, options in [
      ('font-name', 'Interface font', {name.split(',')[0] + ' 11' for name in fonts}),
      ('icon-theme', 'Icon theme', {folder.name for folder in icons if (folder / 'index.theme').exists()}),
      ('cursor-theme', 'Cursor theme', {folder.name for folder in icons if (folder / 'cursors').is_dir()}),
      ('cursor-size', 'Cursor size', {16, 20, 24, 28, 32, 36, 48, 64}),
      ('accent-color', 'Accent color', set())]:
    if not schema.has_key(key):
      continue
    if key == 'accent-color':
      options = set(schema.get_key(key).get_range().unpack()[1])
    current = settings[key]
    options.add(current)
    if action == 'set' and args['key'] == key:
      if not settings.is_writable(key) or args['value'] not in options:
        raise ValueError('Option unavailable.')
      value = str(args['value'])
      if not value.isprintable() or '"' in value or '\\' in value:
        raise ValueError('Unsupported toolkit setting.')
      values = overrides()
      values[key] = value
      if key == 'accent-color':
        values['border'] = ACCENTS[value]
      if key in ('cursor-size', 'cursor-theme'):
        values.setdefault('cursor-theme', settings['cursor-theme'])
        values.setdefault('cursor-size', str(settings['cursor-size']))
      sync(values)
      atomic_write(STATE, ''.join(f'{k}={v}\n' for k, v in values.items()))
      settings[key] = args['value']
      Gio.Settings.sync()
      current = settings[key]
      if key.startswith('cursor-') and os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'):
        command('hyprctl', 'setcursor', values['cursor-theme'], values['cursor-size'])
    choices.append({'key': key, 'label': title, 'options': sorted(options), 'current': current,
      'writable': settings.is_writable(key)})
  return {'mode': mode, 'choices': choices}


if __name__ == '__main__':
  if sys.argv[1:] in (['restore', 'dark'], ['restore', 'light']):
    sync(overrides(), sys.argv[2])
  else:
    serve(handle)
