#!/usr/bin/env python3
"""USB storage inventory and udiskie lifecycle for System Settings."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

import settings

RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / f"dotfiles-usb-storage-{os.getuid()}"
PIDFILE = RUNTIME.with_suffix(".pid")


def run(args, timeout=15):
  return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout)


def automount_preference():
  return settings.load()["storage"]["usbAutomount"]


def pid():
  try:
    value = int(PIDFILE.read_text())
    os.kill(value, 0)
    return value
  except (OSError, ValueError):
    PIDFILE.unlink(missing_ok=True)
    return None


def start_automount():
  if pid():
    return
  RUNTIME.parent.mkdir(parents=True, exist_ok=True)
  process = subprocess.Popen(["udiskie", "-a"], stdin=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
  PIDFILE.write_text(str(process.pid))


def stop_automount():
  process_id = pid()
  if process_id:
    os.kill(process_id, signal.SIGTERM)
    for _ in range(20):
      try:
        os.kill(process_id, 0)
      except ProcessLookupError:
        break
      time.sleep(0.05)
    else:
      os.kill(process_id, signal.SIGKILL)
  PIDFILE.unlink(missing_ok=True)


def configured_mounts():
  result = subprocess.run(["findmnt", "--fstab", "--json", "--output", "SOURCE,TARGET,FSTYPE"],
    capture_output=True, text=True, timeout=15)
  # An empty or comment-only fstab produces no matches and no diagnostic.
  if result.returncode == 1 and not result.stdout and not result.stderr:
    return []
  result.check_returncode()
  system_roots = ("/boot", "/efi", "/home", "/usr", "/var", "/etc", "/opt")
  excluded = {"swap", "none", "proc", "sysfs", "tmpfs", "devtmpfs", "cgroup", "cgroup2", "overlay"}
  entries = []
  for entry in json.loads(result.stdout)["filesystems"]:
    target = entry.get("target")
    if not target or target == "/" or entry.get("fstype") in excluded:
      continue
    if not any(target == root or target.startswith(root + "/") for root in system_roots):
      entries.append(entry)
  return entries


def active_mounts():
  configured = configured_mounts()
  if not configured:
    return []
  result = run(["findmnt", "--list", "--json", "--output", "SOURCE,TARGET,FSTYPE"])
  mounted = {m["target"]: m for m in json.loads(result.stdout)["filesystems"] if m.get("fstype") != "autofs"}
  mounts = []
  for entry in configured:
    target = entry["target"]
    active = mounted.get(target)
    if active:
      mounts.append({"source": active.get("source") or entry.get("source", "Unknown source"),
        "target": target, "filesystem": active.get("fstype") or entry.get("fstype", "")})
  return mounts


def snapshot():
  result = run(["lsblk", "--json", "--bytes", "--output", "NAME,PATH,TYPE,TRAN,RM,HOTPLUG,LABEL,FSTYPE,SIZE,MOUNTPOINTS"])
  devices = []
  for disk in json.loads(result.stdout).get("blockdevices", []):
    if disk.get("type") != "disk" or disk.get("tran") != "usb":
      continue
    volumes = []
    for part in disk.get("children", []):
      if part.get("type") not in ("part", "crypt", "lvm"):
        continue
      mounts = [mount for mount in (part.get("mountpoints") or []) if mount]
      volumes.append({"path": part.get("path", ""), "name": part.get("label") or Path(part.get("path", "volume")).name,
        "filesystem": part.get("fstype") or "Unknown format", "size": part.get("size") or 0, "mounts": mounts})
    devices.append({"id": disk.get("path", disk.get("name")), "name": disk.get("label") or disk.get("name") or "USB drive",
      "size": disk.get("size") or 0, "volumes": volumes})
  print(json.dumps({"devices": devices, "fstabMounts": active_mounts(), "automount": automount_preference()}))


def main():
  action = sys.argv[1] if len(sys.argv) > 1 else "snapshot"
  if action == "startup":
    if automount_preference(): start_automount()
    return
  if action == "snapshot":
    snapshot()
    return
  if action == "automount":
    enabled = sys.argv[2] == "on"
    settings.update({"storage.usbAutomount": enabled})
    if enabled:
      start_automount()
      # Enabling applies to devices already connected as well as future arrivals.
      for device in json.loads(run(["lsblk", "--json", "--tree", "--output", "PATH,TYPE,TRAN"]).stdout).get("blockdevices", []):
        if device.get("type") != "disk" or device.get("tran") != "usb":
          continue
        for volume in device.get("children", []):
          if volume.get("type") == "part":
            subprocess.run(["udisksctl", "mount", "--block-device", volume["path"]], capture_output=True, text=True, timeout=30)
    else:
      stop_automount()
    return
  if action in ("mount", "unmount") and len(sys.argv) == 3:
    command = "mount" if action == "mount" else "unmount"
    print(run(["udisksctl", command, "--block-device", sys.argv[2]], timeout=45).stdout.strip())
    return
  if action == "unmount-fstab" and len(sys.argv) == 3:
    print(run(["umount", "--", sys.argv[2]], timeout=45).stdout.strip() or "Unmounted " + sys.argv[2])
    return
  raise ValueError("Usage: usb-storage.py snapshot|startup|automount on|off|mount|unmount DEVICE")


if __name__ == "__main__":
  try:
    main()
  except (OSError, ValueError, TypeError, subprocess.SubprocessError, KeyError) as error:
    print(str(error), file=sys.stderr)
    raise SystemExit(1)
