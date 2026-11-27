import json
import os
import sys
import tempfile
import time
from pathlib import Path


overrides = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
data_home = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
data_dir = data_home / "opencode-voice"
data_dir.mkdir(parents=True, exist_ok=True)
settings_path = data_dir / "settings.json"
lock = data_dir / "settings.lock"

# Use the same directory lock as the plugin's settings menu.
deadline = time.monotonic() + 6
while True:
  try:
    lock.mkdir()
  except FileExistsError:
    if time.monotonic() >= deadline:
      sys.exit(f"OpenCode Voice settings are locked: {lock}")
    time.sleep(0.02)
  else:
    break

try:
  try:
    settings = json.loads(settings_path.read_text(encoding="utf-8"))
  except FileNotFoundError:
    settings = {}
  merged = {**settings, **overrides}
  if merged != settings:
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=data_dir, delete=False) as temporary:
      temporary_path = Path(temporary.name)
      try:
        json.dump(merged, temporary, indent=2, ensure_ascii=False)
        temporary.write("\n")
        temporary.close()
        temporary_path.replace(settings_path)
      finally:
        temporary_path.unlink(missing_ok=True)
finally:
  lock.rmdir()
