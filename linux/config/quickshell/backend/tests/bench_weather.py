"""Run with python tests/bench_weather.py [path/to/qs-backend]."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

from action_bench import bench


ROOT = Path(__file__).resolve().parents[1]


def weather_fixture(root):
  today = int(time.time()) // 86400 * 86400
  current = dict(time=today, temperature_2m=12, apparent_temperature=10,
                 relative_humidity_2m=50, wind_speed_10m=3, weather_code=0, is_day=1)
  daily = dict(time=[today+i*86400 for i in range(4)], weather_code=[0]*4,
               temperature_2m_min=[8]*4, temperature_2m_max=[15]*4,
               sunrise=[today+21600], sunset=[today+64800])
  hourly = dict(time=[today+i*3600 for i in range(96)], precipitation_probability=[20]*96)
  (root / 'forecast').write_text(json.dumps(dict(utc_offset_seconds=0, current=current, daily=daily, hourly=hourly)))
  return """case "$*" in
    *ipwho.is*) echo '{"success":true,"city":"Test","latitude":59,"longitude":10,"timezone":{"id":"Europe/Oslo"}}' ;;
    */forecast) /bin/cat "$HOME/forecast" ;;
    *) exit 1 ;;
  esac"""


def main(binary, root):
  prefs = root / "preferences.json"
  settings = json.loads((ROOT.parents[1] / "system-settings/preferences.json").read_text())
  settings["weather"] = dict(locationMode="automatic", city="Test", units="metric")
  prefs.write_text(json.dumps(settings))
  env = dict(HOME=str(root), PATH=str(root), XDG_CACHE_HOME=str(root),
             XDG_RUNTIME_DIR=str(root), DOTFILES_PREFERENCES=str(prefs),
             DBUS_SYSTEM_BUS_ADDRESS=f"unix:path={root}/missing",
             DBUS_SESSION_BUS_ADDRESS=f"unix:path={root}/missing")

  def stub(name, body):
    file = root / name
    file.write_text("#!/bin/sh\n" + body + "\n")
    file.chmod(0o700)

  stub("curl", weather_fixture(root))
  stub("nmcli", "echo ethernet")
  stub("timedatectl", """case "$1" in
    show) if test -f "$HOME/applied"; then /bin/rm "$HOME/applied"; echo Europe/Oslo; else echo UTC; fi ;;
    set-timezone) test "$2" = Europe/Oslo && : > "$HOME/applied" ;;
    *) exit 1 ;;
  esac""")
  for extra in [["--refresh"], []]:
    result = json.loads(bench(binary, env, ["weather", "snapshot", *extra]))
    assert result["city"] == "Test" and not result["stale"]
  check = json.loads(bench(binary, env, ["timezone", "check"]))
  # The safety guard also checks the host's read-only /sys/class/net.
  if check["safe"]:
    assert check == dict(safe=True, zone="Europe/Oslo", current="UTC")
    applied = bench(binary, env, ["timezone", "apply", "Europe/Oslo", "UTC"])
    assert json.loads(applied) == dict(safe=True, applied="Europe/Oslo")
  else:
    print("Host tunnel guard active; skipped timezone apply")
  cli = [binary, "session-lock", "quote"]
  quote = bench(binary, env, ["quote"], cli=cli)
  assert quote.strip() and quote.strip() == subprocess.check_output(cli, env=env, text=True).strip()


if __name__ == "__main__":
  with tempfile.TemporaryDirectory() as tmp:
    main(Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "target/release/qs-backend",
         Path(tmp))
