#!/usr/bin/env python3
"""Keep a local login collection for SeaDrive-backed wallpapers."""
import ctypes
import fcntl
import hashlib
import os
from pathlib import Path
import shutil
import signal
import sys
import tempfile
import time

from wallpaper import EXTENSIONS, load, local_path


def exchange(stage, mirror):
  if not mirror.exists():
    stage.rename(mirror)
    return
  # Linux RENAME_EXCHANGE keeps the old collection reachable until commit.
  rename = ctypes.CDLL(None, use_errno=True).renameat2
  if rename(-100, os.fsencode(stage), -100, os.fsencode(mirror), 2):
    code = ctypes.get_errno()
    raise OSError(code, os.strerror(code))


def refresh(source, mirror, limit=0):
  mirror.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
  verify = mirror.exists() and time.time() - mirror.stat().st_mtime >= 7 * 86400
  checked = mirror.stat().st_mtime if mirror.exists() and not verify else time.time()
  total = 0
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
    if not stage.exists():
      raise OSError('No wallpapers available')
    os.utime(stage, (checked, checked))
    exchange(stage, mirror)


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


def main():
  prefs = load()['wallpaper']
  source = local_path(prefs['folder']).absolute()
  if prefs['startupMode'] != 'random' or not source.is_relative_to(Path.home() / 'SeaDrive'):
    return
  data = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')
  mirror = data / 'wallpaper-mirror' / hashlib.sha256(os.fsencode(source)).hexdigest()
  if sys.argv[1] == 'path':
    if mirror.is_dir():
      print(mirror)
    return
  if sys.argv[1] != 'refresh':
    raise ValueError('Expected path or refresh.')
  with locked(mirror):
    signal.signal(signal.SIGALRM, expired)
    signal.alarm(175)
    for delay in (0, 1, 2, 4, 8, 15, 30):
      time.sleep(delay)
      try:
        refresh(source, mirror)
        return
      except TimeoutError:
        raise
      except OSError:
        if delay == 30:
          raise


if __name__ == '__main__':
  try:
    main()
  except (ValueError, OSError) as error:
    sys.exit(str(error))
