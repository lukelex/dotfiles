"""Read and write named portable settings profiles without applying them."""
import json
import os
from pathlib import Path
import sys
from urllib.parse import unquote, urlsplit

from settings import RESET_VALUES, load, validate


def local_file(url):
  parsed = urlsplit(url)
  if parsed.scheme != 'file' or parsed.netloc not in ('', 'localhost'):
    raise ValueError('Choose a local JSON file.')
  path = Path(unquote(parsed.path))
  if not path.is_absolute() or path.suffix.lower() != '.json':
    raise ValueError('Choose a JSON file.')
  return path


def preview(path):
  if not path.is_file() or path.stat().st_size > 65536:
    raise ValueError('Choose a settings profile smaller than 64 KiB.')
  profile = json.loads(path.read_text(encoding='utf-8'))
  if not isinstance(profile, dict) or profile.get('format') != 'dotfiles-settings-v1':
    raise ValueError('Unsupported settings profile.')
  values = profile.get('values')
  if not isinstance(values, dict) or not values or values.keys() - RESET_VALUES.keys():
    raise ValueError('Profile contains missing or unsupported preferences.')
  data = load()
  for key, value in values.items():
    section, name = key.split('.')
    data[section][name] = value
  validate(data)
  return values


def export(path, keys):
  if not isinstance(keys, list) or not keys or set(keys) - RESET_VALUES.keys():
    raise ValueError('Choose supported preferences.')
  data = load()
  values = {}
  for key in keys:
    section, name = key.split('.')
    values[key] = data[section][name]
  profile = {'format': 'dotfiles-settings-v1', 'values': values}
  try:
    with open(path, 'x', encoding='utf-8', opener=lambda name, flags: os.open(name, flags, 0o600)) as stream:
      json.dump(profile, stream, indent=2)
      stream.write('\n')
  except FileExistsError:
    raise ValueError('That name is already in use. Choose a new profile name.') from None


if __name__ == '__main__':
  try:
    path = local_file(sys.argv[2])
    if sys.argv[1] == 'export':
      export(path, json.loads(sys.argv[3]))
    elif sys.argv[1] == 'preview':
      print(json.dumps(preview(path)))
    else:
      raise ValueError('Unknown profile action.')
  except (ValueError, OSError, KeyError, IndexError, TypeError, RecursionError) as error:
    sys.exit(str(error))
