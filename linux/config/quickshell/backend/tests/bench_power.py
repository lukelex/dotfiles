"""Compare CLI and resident power actions without using the live desktop or sysfs."""
import json
from pathlib import Path
import sys
import tempfile

from gi.repository import Gio, GLib
from action_bench import bench
from notifications import notifications

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from benchmark import bluez


def measure(binary, root, address, notices):
  env = dict(HOME=root, PATH=root, XDG_RUNTIME_DIR=root, XDG_CACHE_HOME=root,
             HYPRLAND_INSTANCE_SIGNATURE='fixture', DBUS_SESSION_BUS_ADDRESS=address,
             DBUS_SYSTEM_BUS_ADDRESS=address,
             DOTFILES_PREFERENCES=ROOT.parent.parent/'system-settings/preferences.json')
  prefs = json.loads(env['DOTFILES_PREFERENCES'].read_text())
  prefs['power'].update(lowThreshold=20, criticalThreshold=14, urgentThreshold=9,
                        finalThreshold=5, lowWarningEnabled=True)
  env['DOTFILES_PREFERENCES'] = root/'preferences.json'
  env['DOTFILES_PREFERENCES'].write_text(json.dumps(prefs))
  for name in ['systemctl', 'gammastep', 'xautolock', 'xset', 'u_performance-profile']:
    path = root/name
    path.write_text('#!/bin/sh\necho "$@" >> "$HOME/calls"\n'
                    'if [ "$2" = show ]; then echo active; fi\n')
    path.chmod(0o755)

  runs = 11
  expected = 2 * (runs + 1)  # CLI and resident, including warmup

  def compare(*args):
    bench(binary, env, list(args), runs=runs)

  compare('battery', 'warn', 'discharging', '72.00000')
  assert not notices
  bench(binary, env, ['battery', 'warn', 'discharging', '15'], runs=runs,
        prepare=lambda: (root/'battery-low-notified').unlink(missing_ok=True))
  assert notices == ['battery-low'] * expected
  compare('battery', 'lower-profile')
  for event, state, tag in [('plugged', 'charging', 'battery-charging'),
                            ('unplugged', 'discharging', 'battery')]:
    notices.clear()
    compare('battery', 'power', event, '72', state)
    assert notices == [tag] * expected

  compare('helper', 'keep-awake', 'off', '1200')
  compare('helper', 'nightmode', 'toggle')
  calls = (root/'calls').read_text().splitlines()
  assert calls.count('dpms 1200 0 0') == calls.count('-x') == expected
  assert (root/'.local/state/dotfiles/night-mode-last-off').exists()
  assert calls.count('prev') == expected

  bus, loop = bluez(address)
  try:
    bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                  'RequestName', GLib.Variant('(su)', ('in.co.funinkina.Daemon', 0)), None, 0, 3000, None)
    xml = ('<node><interface name="in.co.funinkina.Effects1">'
           '<method name="SetBypass"><arg type="b"/></method></interface></node>')
    effects = []

    def bypass(conn, sender, path, interface, method, params, invocation):
      effects.append(params.unpack()[0])
      invocation.return_value(None)

    bus.register_object('/in/co/funinkina/Daemon', Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],
                        bypass, None, None)
    compare('helper', 'open-effects', '--on')
    assert effects == [True] * expected
  finally:
    loop.quit()
    bus.close_sync(None)


if __name__ == '__main__':
  notices = []
  with tempfile.TemporaryDirectory() as tmp, notifications(lambda *a: notices.append(a[6]['wired-tag'])) as address:
    measure(Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT/'target/release/qs-backend',
            Path(tmp), address, notices)
