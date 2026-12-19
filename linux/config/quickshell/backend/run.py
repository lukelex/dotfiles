"""Run one standalone monitor for comparison, without changing the live shell."""

import argparse
import os
from pathlib import Path
import sys

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("implementation", choices=["python", "rust"])
parser.add_argument("module", choices=["webcam", "x11-input", "bluetooth", "usb-storage"])
args = parser.parse_args()

if args.implementation == "python":
  if args.module == "usb-storage":
    os.execv(sys.executable, [sys.executable, "-B", "-S", root.parent.parent / "system-settings/usb-storage.py", "snapshot"])
  if args.module == "bluetooth":
    os.execv(sys.executable, [sys.executable, "-B", root.parent / "bluetooth-agent.py"])
  script = (root.parent / "scripts/webcam-status.py" if args.module == "webcam"
            else root.parent.parent / "system-settings/x11_input.py")
  os.execv(sys.executable, [sys.executable, "-S", script])

binary = root / "target/release/qs-backend"
if not binary.is_file():
  parser.error("build first with cargo build --release --locked")
os.execv(binary, [binary, args.module] + (["snapshot"] if args.module == "usb-storage" else []))
