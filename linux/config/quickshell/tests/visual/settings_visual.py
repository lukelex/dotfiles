"""Render synthetic settings states and compare to a local, reviewed baseline."""
import argparse
import filecmp
import os
from pathlib import Path
import subprocess
import tempfile
from settings_pages import prepare

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path, help="New directory for the rendered PNG files")
parser.add_argument("--compare", type=Path, help="Previously reviewed output directory")
parser.add_argument("--bluetooth", action="store_true", help="Render Bluetooth popup states")
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=False)
fixture = Path(__file__).resolve().with_name("BluetoothVisual.qml" if args.bluetooth else "SettingsVisual.qml")
with tempfile.TemporaryDirectory() as work:
  # LockSettingsPreview reads Quickshell services. Use the same inert imports as the page captures.
  imports = []
  if not args.bluetooth:
    prepare(Path(work))
    imports = ["-import", work]
  subprocess.run([os.environ.get("QMLTESTRUNNER", "/usr/lib/qt6/bin/qmltestrunner"), *imports, "-input", str(fixture)],
    cwd=args.output, check=True, env={**os.environ, "QT_QPA_PLATFORM": "offscreen",
      "QT_QUICK_BACKEND": "software", "QT_SCALE_FACTOR": "1", "LC_ALL": "C"})
images = sorted(args.output.glob("*.png"))
expected = 36 if args.bluetooth else 16
if len(images) != expected:
  raise SystemExit(f"Expected {expected} images, got {len(images)}")
if args.compare:
  changed = [p.name for p in images if not (args.compare / p.name).is_file()
    or not filecmp.cmp(p, args.compare / p.name, shallow=False)]
  if changed:
    raise SystemExit("Missing or changed snapshots:\n" + "\n".join(changed))
