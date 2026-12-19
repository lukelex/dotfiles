"""Theme mode and desktop interface settings supported by installed schemas."""
from pathlib import Path
from desktop_page import command, serve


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
      settings[key] = args['value']
      Gio.Settings.sync()
      current = settings[key]
    choices.append({'key': key, 'label': title, 'options': sorted(options), 'current': current,
      'writable': settings.is_writable(key)})
  return {'mode': mode, 'choices': choices}


if __name__ == '__main__':
  serve(handle)
