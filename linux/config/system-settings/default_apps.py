"""XDG default applications. Preserve dotpkg symlinks and unrelated associations."""
from desktop_page import CONFIG, serve
from settings import atomic_write

ROLES = {
  'Browser': ['x-scheme-handler/http', 'x-scheme-handler/https', 'text/html', 'application/xhtml+xml'],
  'Text editor': ['text/plain'],
  'File manager': ['inode/directory'],
  'Email': ['x-scheme-handler/mailto'],
  'PDF viewer': ['application/pdf'],
  'Image viewer': ['image/png', 'image/jpeg', 'image/webp', 'image/gif'],
  'Terminal': [],
}


def set_default(types, app):
  path = (CONFIG / ('mimeapps.list' if types else 'xdg-terminals.list')).resolve()
  lines = path.read_text().splitlines() if path.exists() else []
  if types:
    header = '[Default Applications]'
    if header not in lines:
      lines.extend(['', header])
    start = lines.index(header) + 1
    end = next((i for i in range(start, len(lines)) if lines[i].startswith('[')), len(lines))
    lines[start:end] = [f'{mime}={app};' for mime in types] + [
      line for line in lines[start:end] if line.partition('=')[0].strip() not in types]
  else:
    lines = [app] + [line for line in lines if line != app]
  atomic_write(path, '\n'.join(lines) + '\n')


def handle(action, args):
  from gi.repository import Gio
  apps = [app for app in Gio.AppInfo.get_all() if app.get_id() and app.should_show()]
  roles = []
  for title, types in ROLES.items():
    options = []
    for app in apps:
      if types:
        if not set(types).intersection(app.get_supported_types() or []):
          continue
      elif 'TerminalEmulator' not in (app.get_categories() or '').split(';'):
        continue
      options.append({'name': app.get_display_name(), 'id': app.get_id()})
    if action == 'set' and args['role'] == title:
      if args['app'] not in [option['id'] for option in options]:
        raise ValueError('Application no longer available.')
      set_default(types, args['app'])
      return {**handle('read', {}), 'notice': title + ' preference saved.'}
    if types:
      current = Gio.AppInfo.get_default_for_type(types[0], False)
      selected = current.get_id() if current else ''
    else:
      path = CONFIG / 'xdg-terminals.list'
      selected = next((line for line in path.read_text().splitlines() if line.endswith('.desktop')), '') if path.exists() else ''
    roles.append({'title': title, 'options': sorted(options, key=lambda opt: opt['name'].casefold()),
      'detail': ', '.join(types) or 'For launchers supporting xdg-terminal-exec.', 'current': selected})
  return {'roles': roles}


if __name__ == '__main__':
  serve(handle)
