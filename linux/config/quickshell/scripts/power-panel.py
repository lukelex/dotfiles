"""Read UPower history and toggle the device's configured charging limit."""
import hashlib
import json
import math
import sys
import time

from gi.repository import Gio, GLib

SERVICE = "org.freedesktop.UPower"
ROOT = "/org/freedesktop/UPower"
DEVICE = SERVICE + ".Device"


def call(path, interface, method, args=None):
  return bus.call_sync(SERVICE, path, interface, method, args, None,
                       Gio.DBusCallFlags.NONE, 3000, None).unpack()


def properties(path):
  return call(path, "org.freedesktop.DBus.Properties", "GetAll",
              GLib.Variant("(s)", (DEVICE,)))[0]


def snapshot(action=None):
  batteries = []
  for path in call(ROOT, SERVICE, "EnumerateDevices")[0]:
    if path.startswith(ROOT + "/devices/battery_"):
      info = properties(path)
      if info["Type"] == 2 and info["IsPresent"] and info["PowerSupply"]:
        batteries.append((path, info))
  # The bar reports aggregate charge. Avoid attributing one pack's readings
  # or charging policy to a multi-battery system.
  if len(batteries) != 1:
    return {}
  path, info = batteries[0]
  result = {}
  if info.get("ChargeThresholdSupported"):
    identity = hashlib.sha256(json.dumps([path, info["Model"], info["Serial"]]).encode()).hexdigest()
    if action and action["device"] == identity and type(action["limited"]) is bool:
      call(path, DEVICE, "EnableChargeThreshold", GLib.Variant("(b)", (action["limited"],)))
      info = properties(path)
    end = info.get("ChargeEndThreshold", 0)
    result.update(device=identity, limited=info["ChargeThresholdEnabled"],
                  limit=end if 0 < end < 100 else None)
  if info.get("HasHistory"):
    try:
      rows = call(path, DEVICE, "GetHistory", GLib.Variant("(suu)", ("rate", 1800, 120)))[0]
    except GLib.Error:
      rows = []
    now = int(time.time())
    result["samples"] = sorted([stamp - now, watts, state] for stamp, watts, state in rows
                               if state in (1, 2) and now - 1800 <= stamp <= now
                               and math.isfinite(watts) and watts > 0)
  return result


if __name__ == "__main__":
  bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
  print(json.dumps(snapshot(json.loads(sys.argv[1]) if len(sys.argv) > 1 else None)))
