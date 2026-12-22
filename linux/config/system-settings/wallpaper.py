#!/usr/bin/env python3
"""Wallpaper actions sharing the existing ~/wallpaper.png and native backends."""
import argparse
import errno
import filecmp
import fcntl
import hashlib
import json
import os
from pathlib import Path
import random
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urlparse

from settings import atomic_write, load, run

EXTENSIONS = {'.png', '.jpg', '.jpeg', '.webp', '.bmp', '.gif'}
POSITIONS = {'fill': ('--zoom', 'crop'), 'fit': ('--maximize', 'fit'),
             'center': ('--center', 'no'), 'stretch': ('--stretch', 'stretch')}
DISPLAYS = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share') / 'wallpaper-displays'
LAYOUT = DISPLAYS / 'layout.json'


def layout():
  return json.loads(LAYOUT.read_text()) if LAYOUT.exists() else {'position': 'fill', 'outputs': {}}


def output_file(name):
  if not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.:-]{0,127}', name) or name == 'all':
    raise ValueError('Invalid display name.')
  return DISPLAYS / (hashlib.sha256(name.encode()).hexdigest() + '.png')


def connected():
  if os.environ.get('XDG_SESSION_TYPE') == 'wayland':
    data = subprocess.check_output(['hyprctl', '-j', 'monitors'], timeout=5)
    return {monitor['name'] for monitor in json.loads(data)}
  data = subprocess.check_output(['xrandr', '--current'], timeout=5, text=True)
  return set(re.findall(r'^(\S+) connected (?:primary )?\d+x\d+', data, re.M))


def local_path(value):
  if value.startswith('file:'):
    url = urlparse(value)
    if url.netloc not in ('', 'localhost'):
      raise ValueError('Wallpaper must be a local file')
    value = unquote(url.path)
  return Path(value).expanduser()


def restore(config=None, selected_output=""):
  config = layout() if config is None else config
  path = Path.home() / 'wallpaper.png'
  targets = []
  if config['outputs']:
    outputs = connected()
    if selected_output and selected_output not in outputs:
      raise ValueError('Display disconnected. Select a connected display.')
    for name in sorted(outputs):
      if name in config['outputs']:
        targets.append((name, output_file(name), config['outputs'][name]))
      elif path.is_file():
        targets.append((name, path, config['position']))
  elif path.is_file():
    targets.append(('', path, config['position']))
  if not targets:
    raise ValueError('No saved wallpaper. Choose an image or use Shuffle now.')
  if os.environ.get('XDG_SESSION_TYPE') == 'wayland':
    for name, image, mode in targets:
      args = ['--outputs', name] if name else []
      run('awww', 'img', str(image), *args, '--resize', POSITIONS[mode][1], '--transition-type', 'wipe')
  else:
    args = []
    for name, image, mode in targets:
      if name:
        args.extend(['--output', name])
      args.extend([POSITIONS[mode][0], str(image)])
    run('xwallpaper', *args)


def choose(path, skip_current=False, crop=None, output='', position=None):
  path = local_path(str(path))
  if not path.is_file() or path.suffix.lower() not in EXTENSIONS:
    raise ValueError('Choose a supported image file')
  config = layout()
  old_outputs = set(config['outputs'])
  destination = output_file(output) if output else Path.home() / 'wallpaper.png'
  if output:
    config['outputs'][output] = position or 'fill'
  elif position:
    config = {'position': position, 'outputs': {}}
  fd, name = tempfile.mkstemp(prefix='.wallpaper-', dir=destination.parent)
  os.close(fd)
  backup = None
  try:
    if crop:
      geometry, gravity = crop
      if not re.fullmatch(r'[1-9]\d{0,4}x[1-9]\d{0,4}', geometry) or gravity not in ('NorthWest', 'Center', 'SouthEast'):
        raise ValueError('Invalid wallpaper crop.')
      run('magick', str(path.resolve()) + '[0]', '-auto-orient', '-resize', geometry + '^',
        '-gravity', gravity, '-extent', geometry, 'png:' + name)
    else:
      shutil.copyfile(path, name)
    if skip_current and destination.is_file() and filecmp.cmp(name, destination, shallow=False):
      return False
    if destination.is_file():
      fd, backup = tempfile.mkstemp(prefix='.wallpaper-backup-', dir=destination.parent)
      os.close(fd)
      shutil.copyfile(destination, backup)
    os.replace(name, destination)
    try:
      restore(config, output)
      if output or position:
        if config == {'position': 'fill', 'outputs': {}}:
          LAYOUT.unlink(missing_ok=True)
        else:
          atomic_write(LAYOUT, json.dumps(config))
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError):
      if backup:
        os.replace(backup, destination)
      else:
        destination.unlink(missing_ok=True)
      raise
    for removed in old_outputs - set(config['outputs']):
      output_file(removed).unlink(missing_ok=True)
    return True
  finally:
    Path(name).unlink(missing_ok=True)
    if backup:
      Path(backup).unlink(missing_ok=True)


def screen_size():
  try:
    if os.environ.get('XDG_SESSION_TYPE') == 'wayland':
      monitors = json.loads(subprocess.check_output(['hyprctl', 'monitors', '-j'], text=True, stderr=subprocess.DEVNULL))
      monitor = next((m for m in monitors if m.get('focused')), monitors[0])
      return int(monitor['width']), int(monitor['height'])
    output = subprocess.check_output(['xrandr', '--current'], text=True, stderr=subprocess.DEVNULL)
    connected = [line for line in output.splitlines() if re.search(r'\bconnected\b', line) and ' disconnected' not in line]
    line = next((line for line in connected if ' primary ' in line), connected[0])
    size = re.search(r'\b(\d+)x(\d+)\+\d+\+\d+', line)
    if size:
      return int(size[1]), int(size[2])
  except (OSError, subprocess.CalledProcessError, ValueError, IndexError, KeyError, TypeError):
    pass
  return None


def suitable_images(images, width, height):
  def fits(image_width, image_height):
    # Allow a little cropping, but avoid upscaling or losing much of the image.
    return (image_width >= width and image_height >= height and image_width and image_height
            and min(image_width * height, image_height * width) / max(image_width * height, image_height * width) >= 0.85)

  suitable = []
  # Bound command-line length for large wallpaper collections.
  for offset in range(0, len(images), 128):
    batch = images[offset:offset + 128]
    by_name = {str(image): image for image in batch if '\n' not in str(image)}
    try:
      result = subprocess.run(
        ['magick', 'identify', '-ping', '-format', '%i\t%w %h\n',
         *(name + '[0]' for name in by_name)],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    except OSError:
      continue
    # ImageMagick can report a bad image while still returning dimensions for
    # the other files in the batch. Match by name rather than output position.
    for line in result.stdout.splitlines():
      name, separator, dimensions = line.rpartition('\t')
      if not separator or name not in by_name:
        continue
      try:
        image_width, image_height = map(int, dimensions.split())
      except ValueError:
        continue
      if fits(image_width, image_height):
        suitable.append(by_name[name])
    # Newlines in filenames cannot be unambiguously parsed from identify's
    # line-oriented output; inspect those rare images separately.
    for image in batch:
      if '\n' not in str(image):
        continue
      try:
        dimensions = subprocess.check_output(
          ['magick', 'identify', '-ping', '-format', '%w %h', str(image) + '[0]'],
          text=True, stderr=subprocess.DEVNULL)
        image_width, image_height = map(int, dimensions.split())
        if fits(image_width, image_height):
          suitable.append(image)
      except (OSError, subprocess.CalledProcessError, ValueError, ZeroDivisionError):
        continue
  return suitable


def random_wallpaper(folder):
  folder = local_path(folder)
  if not folder.is_dir():
    raise ValueError('Wallpaper folder does not exist: ' + str(folder))
  images = sorted(p for p in folder.rglob('*') if p.is_file() and p.suffix.lower() in EXTENSIONS)
  if not images:
    raise ValueError('No supported images in wallpaper folder')
  size = screen_size()
  matching = suitable_images(images, *size) if size and all(size) else []
  candidates = list(matching)
  random.shuffle(candidates)
  remaining = [image for image in images if image not in matching]
  random.shuffle(remaining)
  candidates.extend(remaining)
  last_error = None
  for image in candidates:
    try:
      if choose(image, skip_current=True):
        return image
    except OSError as error:
      # SeaDrive can expose an image's header but fail while reading the full
      # file. Try another candidate, without hiding local write/backend errors.
      if error.errno != errno.EIO or error.filename != str(image):
        raise
      last_error = error
  if last_error:
    raise last_error
  raise ValueError('No different wallpaper found in wallpaper folder')


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('action', choices=['startup', 'restore', 'random', 'choose'])
  parser.add_argument('path', nargs='?')
  parser.add_argument('--crop', nargs=2, metavar=('SIZE', 'GRAVITY'))
  parser.add_argument('--position', choices=POSITIONS)
  parser.add_argument('--output', default='')
  args = parser.parse_args()
  DISPLAYS.mkdir(mode=0o700, parents=True, exist_ok=True)
  with (DISPLAYS / 'lock').open('a') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    apply(args)


def apply(args):
  preferences = load()['wallpaper']
  if args.action == 'choose':
    if not args.path:
      raise ValueError('Choose requires an image path')
    choose(args.path, crop=args.crop, output=args.output, position=args.position)
    selected = local_path(args.path)
  elif args.action == 'restore' or args.action == 'startup' and preferences['startupMode'] == 'restore':
    restore()
    selected = Path.home() / 'wallpaper.png'
  else:
    selected = random_wallpaper(args.path or preferences['folder'])
  print(selected)


if __name__ == '__main__':
  try:
    main()
  except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, KeyError) as error:
    print(str(error), file=sys.stderr)
    sys.exit(1)
