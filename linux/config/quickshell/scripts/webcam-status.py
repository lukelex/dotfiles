"""Observe open webcam descriptors without opening a camera or requesting capture."""

import json
import os
from pathlib import Path
import time


def usage(sysfs=Path("/sys/class/video4linux"), proc=Path("/proc")):
  devices = {}
  for node in sysfs.glob("video*"):
    try:
      # UVC webcams expose capture at index 0 and metadata at index 1.
      # Ignore metadata-only access, which does not use the camera image.
      if (node / "index").read_text().strip() == "0":
        device = "/dev/" + node.name
        try:
          devices[device] = (node / "name").read_text().strip() or device
        except OSError:
          devices[device] = device
    except OSError:
      continue
  if not devices:
    return []

  users = set()
  for pid in os.listdir(proc):
    if not pid.isdigit():
      continue
    try:
      # Avoid building Path objects for every descriptor on the desktop.
      # Resolve process metadata only after finding a matching camera.
      directory = os.path.join(proc, pid, "fd")
      for descriptor in os.listdir(directory):
        try:
          device = os.readlink(directory + "/" + descriptor)
          if device in devices:
            process = proc / pid
            name = process_name(process)
            # The effects daemon is an intermediary, not a camera consumer.
            # Its virtual camera's actual consumers are observed via PipeWire.
            if name != "openeffectsd" and not is_camera_settings(process):
              users.add((name, device))
        except OSError:
          continue
    except OSError:
      # Processes can exit during the scan; other users may be inaccessible.
      continue
  return [{"name": name, "devicePath": device, "deviceName": devices[device]}
          for name, device in sorted(users)]


def applications(sysfs=Path("/sys/class/video4linux"), proc=Path("/proc")):
  return sorted({entry["name"] for entry in usage(sysfs, proc)}, key=str.casefold)


def is_camera_settings(process):
  # CameraCtrls holds a control descriptor open even without a preview.
  # Match the script, not the Python interpreter used by other camera apps.
  try:
    argv = (process / "cmdline").read_bytes().split(b"\0")
    executable = Path(os.fsdecode(argv[0])).name
    script = Path(os.fsdecode(argv[1])).name if len(argv) > 1 else ""
    settings_apps = {"cameractrlsgtk", "cameractrlsgtk4"}
    return executable in settings_apps or (executable.startswith("python") and script in settings_apps)
  except OSError:
    return False


def process_name(process):
  try:
    return Path(os.readlink(process / "exe")).name.removesuffix(" (deleted)")
  except OSError:
    pass
  try:
    command = (process / "cmdline").read_bytes().split(b"\0")[0]
    if command:
      # Chromium can rewrite argv[0] to include its child-process arguments.
      return Path(os.fsdecode(command).split(" --", 1)[0]).name
  except OSError:
    pass
  try:
    return (process / "comm").read_text().strip() or "Unknown application"
  except OSError:
    return "Unknown application"


def in_use(sysfs=Path("/sys/class/video4linux"), proc=Path("/proc")):
  return bool(applications(sysfs, proc))


def observe():
  while True:
    start = time.monotonic()
    print(json.dumps(usage()), flush=True)
    time.sleep(max(0, 1 - (time.monotonic() - start)))


if __name__ == "__main__":
  observe()
