"""Shared command boundary for on-demand desktop settings pages."""
import json
import os
from pathlib import Path
import subprocess
import sys

CONFIG = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config')


def command(*args, timeout=10, ok=(0,)):
  result = subprocess.run(args, capture_output=True, text=True, timeout=timeout,
    env={**os.environ, 'LC_ALL': 'C'})
  if result.returncode not in ok:
    raise ValueError(result.stderr.strip() or f'{args[0]} failed.')
  return result.stdout.strip()


def serve(handler):
  try:
    print(json.dumps(handler(sys.argv[1], json.loads(sys.stdin.readline()))))
  except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError, ImportError) as error:
    sys.exit(str(error))
