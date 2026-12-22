#!/usr/bin/env python3
"""Keep a local login collection for SeaDrive-backed wallpapers."""
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import sys
import tempfile
import time

from wallpaper import EXTENSIONS, layout, load, local_path
from settings import atomic_write


def exchange(stage, mirror):
  if not mirror.exists():
    stage.rename(mirror)
    return
  # Linux RENAME_EXCHANGE keeps the old collection reachable until commit.
  rename = ctypes.CDLL(None, use_errno=True).renameat2
  if rename(-100, os.fsencode(stage), -100, os.fsencode(mirror), 2):
    code = ctypes.get_errno()
    raise OSError(code, os.strerror(code))


def refresh(source, mirror, limit=0, progress=False):
  mirror.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
  if mirror.parent.resolve().is_relative_to(source.resolve()):
    raise ValueError('Choose a folder outside the offline storage directory.')
  verify = mirror.exists() and time.time() - mirror.stat().st_mtime >= 7 * 86400
  checked = mirror.stat().st_mtime if mirror.exists() and not verify else time.time()
  total = 0
  count = 0
  last = 0
  with tempfile.TemporaryDirectory(dir=mirror.parent, prefix='.' + mirror.name + '-') as tmp:
    stage = Path(tmp) / 'images'
    for directory, _, files in os.walk(source, onerror=raise_error):
      for name in files:
        image = Path(directory) / name
        if image.suffix.lower() not in EXTENSIONS or image.is_symlink():
          continue
        relative = image.relative_to(source)
        target = stage / relative
        old = mirror / relative
        info = image.stat()
        if not image.is_file():
          continue
        if not info.st_size:
          raise OSError('Empty wallpaper; keeping the last complete collection')
        total += info.st_size
        if limit and total > limit:
          raise ValueError('Collection exceeds the offline storage limit. Increase the limit or choose a smaller folder.')
        target.parent.mkdir(parents=True, exist_ok=True)
        prior = old.stat() if old.is_file() else None
        if not verify and prior and prior.st_size == info.st_size and prior.st_mtime_ns == info.st_mtime_ns:
          os.link(old, target)
        else:
          shutil.copyfile(image, target)
          if target.stat().st_size != info.st_size or image.stat().st_mtime_ns != info.st_mtime_ns:
            raise OSError('Incomplete wallpaper download')
          os.utime(target, ns=(info.st_atime_ns, info.st_mtime_ns))
        count += 1
        if progress and time.monotonic() - last >= 0.25:
          print(json.dumps({'progress': count, 'bytes': total}), flush=True)
          last = time.monotonic()
    if not stage.exists():
      raise OSError('No wallpapers available')
    os.utime(stage, (checked, checked))
    exchange(stage, mirror)
  return {'count': count, 'bytes': total, 'updated': int(time.time())}


def raise_error(error):
  raise error


def locked(mirror):
  mirror.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
  lock = mirror.with_suffix('.lock').open('a')
  try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
  except BlockingIOError:
    lock.close()
    raise ValueError('A wallpaper sync is already running.') from None
  return lock


def expired(*_):
  raise TimeoutError('Wallpaper refresh timed out.')


def report(state, mirror):
  result = dict(state)
  result['layout'] = layout()
  if mirror.is_dir():
    result['url'] = mirror.as_uri()
    result['images'] = sorted(p.as_uri() for p in mirror.rglob('*') if p.suffix.lower() in EXTENSIONS and p.is_file())
  print(json.dumps(result), flush=True)


def main():
  prefs = load()['wallpaper']
  source = local_path(prefs['folder']).absolute()
  data = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')
  mirror = data / 'wallpaper-mirror' / hashlib.sha256(os.fsencode(source)).hexdigest()
  config = mirror.with_suffix('.json')
  action = sys.argv[1]
  if len(sys.argv) > 2 and sys.argv[2] != prefs['folder']:
    raise ValueError('Wallpaper folder changed. Try again.')
  def read():
    return json.loads(config.read_text()) if config.exists() else {
      'enabled': source.is_relative_to(Path.home() / 'SeaDrive'), 'limit': 0}

  state = read()
  if action == 'catalog':
    if not local_path(prefs['folder']).is_absolute():
      raise ValueError('Choose a wallpaper folder first.')
    folder = mirror if state['enabled'] and mirror.is_dir() else source
    rows = []
    for directory, _, files in os.walk(folder, onerror=raise_error):
      parent = Path(directory)
      detail = str(parent.relative_to(folder)) if parent != folder else source.name
      for name in files:
        image = parent / name
        if image.suffix.lower() in EXTENSIONS and image.is_file():
          rows.append({'name': name, 'detail': detail, 'thumbnail': image.as_uri()})
    print(json.dumps(sorted(rows, key=lambda row: (row['detail'], row['name']))))
    return
  if action == 'policy':
    print(json.dumps({'minutes': state.get('minutes', 0), 'layout': layout(),
                      'url': mirror.as_uri() if state['enabled'] and mirror.is_dir() else ''}))
    return
  if action == 'status':
    report(state, mirror)
    return
  if action in ('path', 'refresh') and (not state['enabled'] or prefs['startupMode'] != 'random'):
    return
  if action == 'path':
    if mirror.is_dir():
      print(mirror)
    return
  signal.signal(signal.SIGALRM, expired)
  signal.alarm(175)
  with locked(mirror):
    state = read()
    for stale in mirror.parent.glob('.' + mirror.name + '-*'):
      if stale.is_dir() and not stale.is_symlink():
        shutil.rmtree(stale)
    if action == 'clear':
      if mirror.is_dir():
        shutil.rmtree(mirror)
      for key in ('count', 'bytes', 'updated', 'error'):
        state.pop(key, None)
    elif action in ('enabled', 'limit', 'minutes'):
      value = int(sys.argv[3])
      if value not in {'enabled': (0, 1), 'limit': (0, 256, 1024, 4096, 16384),
                       'minutes': (0, 5, 15, 30, 60, 180, 1440)}[action]:
        raise ValueError('Unsupported wallpaper setting.')
      state[action] = bool(value) if action == 'enabled' else value
    elif action == 'favorite':
      image = local_path(sys.argv[3])
      if not image.is_absolute() or image.suffix.lower() not in EXTENSIONS:
        raise ValueError('Choose a local wallpaper.')
      favorites = state.setdefault('favorites', [])
      if image.as_uri() in favorites:
        favorites.remove(image.as_uri())
      else:
        favorites.append(image.as_uri())
    elif action in ('refresh', 'sync'):
      if not state['enabled']:
        raise ValueError('Enable offline storage first.')
      try:
        for delay in ((0, 1, 2, 4, 8, 15, 30) if action == 'refresh' else (0,)):
          time.sleep(delay)
          try:
            state.update(refresh(source, mirror, state['limit'] * 1024**2, action == 'sync'))
            state.pop('error', None)
            break
          except TimeoutError:
            raise
          except OSError:
            if action == 'sync' or delay == 30:
              raise
      except (ValueError, OSError) as error:
        state['error'] = str(error)
        atomic_write(config, json.dumps(state))
        raise
    else:
      raise ValueError('Unknown wallpaper command.')
    atomic_write(config, json.dumps(state))
    if action != 'refresh':
      report(state, mirror)


if __name__ == '__main__':
  try:
    main()
  except (ValueError, OSError) as error:
    sys.exit(str(error))
