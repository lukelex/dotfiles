#!/usr/bin/env python3
"""Portable desktop preferences. No dependencies; stdout is machine-readable JSON."""
import json
import os
from pathlib import Path
import subprocess
import sys
from zoneinfo import ZoneInfo

DIRECTORY = Path(__file__).resolve().parent
PREFERENCES = Path(os.environ.get("DOTFILES_PREFERENCES", DIRECTORY / "preferences.json"))
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "dotfiles/settings"

SCHEMA = json.loads((DIRECTORY / "schema.json").read_text(encoding="utf-8"))
FIELDS = [(f["key"], f["label"], f["kind"], f["values"], f["session"]) for f in SCHEMA["fields"]]
RESET_VALUES = {f["key"]: f["resetValue"] for f in SCHEMA["fields"] if "resetValue" in f}
TYPES = {t.__name__: t for t in (str, int, bool, list)}
NOTIFICATIONS = {
  key: (TYPES[rule["kind"]], range(rule["min"], rule["max"] + 1) if "min" in rule else rule.get("values"))
  for key, rule in SCHEMA["notifications"].items()
}


def valid_zone(value):
  if value == "":
    return True
  try:
    return isinstance(value, str) and bool(ZoneInfo(value))
  except (ValueError, KeyError, OSError):
    return False


def validate(data):
  if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != 1:
    raise ValueError("Unsupported preferences version")
  zones = data.setdefault("dateTime", {"homeZone": "", "awayZone": ""})
  if zones["homeZone"] and zones["homeZone"] == zones["awayZone"]:
    raise ValueError("Home and away time zones must differ")
  allowed = {"version", "notifications"} | {field[0].split('.')[0] for field in FIELDS}
  if set(data) - allowed:
    raise ValueError("Unknown preferences section")
  for key, _, kind, values, _ in FIELDS:
    section, name = key.split('.')
    value = data[section][name]
    valid = (kind == "boolean" and type(value) is bool
      or kind == "timezone" and valid_zone(value)
      or kind == "text" and isinstance(value, str) and 0 < len(value) <= 200 and not any(ord(c) < 32 for c in value)
      or kind == "choice" and type(value) is type(values[0]) and value in values
      or kind == "number" and type(value) in (int, float) and values[0] <= value <= values[1])
    if not valid:
      raise ValueError(f"Invalid value for {key}")
    if kind == "number" and name not in ("latitude", "longitude", "sensitivity") and type(value) is not int:
      raise ValueError(f"{key} must be a whole number")
  for section in allowed - {"version", "notifications"}:
    names = {key.split('.')[1] for key, *_ in FIELDS if key.startswith(section + '.')}
    if set(data[section]) - names:
      raise ValueError(f"Unknown key in {section}")
  if data["idle"]["x11LockSeconds"] % 60:
    raise ValueError("X11 lock delay must be a whole number of minutes")
  p = data['power']
  if not p['lowThreshold'] > p['criticalThreshold'] > p['urgentThreshold'] > p['finalThreshold']:
    raise ValueError('Battery thresholds must descend: low > critical > urgent > final')
  if data['connectivity']['recoveryThreshold'] <= data['connectivity']['weakThreshold']:
    raise ValueError('Wi-Fi recovery threshold must be greater than the weak threshold')
  if not isinstance(data['notifications'], dict):
    raise ValueError('notifications must be an object')
  for key, value in data["notifications"].items():
    if key not in NOTIFICATIONS:
      raise ValueError(f"Unknown notification preference: {key}")
    kind, values = NOTIFICATIONS[key]
    if type(value) is not kind or values is not None and value not in values:
      raise ValueError(f"Invalid notification preference: {key}")
    if key == "applications":
      seen = set()
      for app in value:
        if not isinstance(app, dict) or set(app) != {"key", "appName", "enabled", "sound"} or not all(isinstance(app[k], str) for k in ("key", "appName")) or not all(type(app[k]) is bool for k in ("enabled", "sound")):
          raise ValueError("Invalid application preference")
        if not app['appName'].strip() or app['key'] != app['appName'].strip().lower() or app['key'] in seen:
          raise ValueError('Application keys must be unique normalized app names')
        seen.add(app['key'])
  return data


def load():
  return validate(json.loads(PREFERENCES.read_text()))


def atomic_write(path, text):
  import tempfile

  path.parent.mkdir(parents=True, exist_ok=True)
  fd, name = tempfile.mkstemp(dir=path.parent, prefix='.' + path.name)
  try:
    with os.fdopen(fd, 'w') as stream:
      stream.write(text)
      stream.flush()
      os.fsync(stream.fileno())
    os.chmod(name, 0o644)
    os.replace(name, path)
  finally:
    if os.path.exists(name):
      os.unlink(name)


def update(changes, expected=None):
  import fcntl

  if not isinstance(changes, dict) or not all(isinstance(key, str) and key.count('.') == 1 for key in changes):
    raise ValueError('patch must be an object with section.key names')
  # One lock across read/merge/validate/rename prevents simultaneous UI/CLI edits losing keys.
  lock = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / f"dotfiles-settings-{os.getuid()}.lock"
  with lock.open('a') as stream:
    fcntl.flock(stream, fcntl.LOCK_EX)
    data = load()
    if expected is not None:
      if not isinstance(expected, dict) or expected.keys() != changes.keys():
        raise ValueError('Expected values must match the edited keys')
      for key, old in expected.items():
        section, name = key.split('.', 1)
        if data[section][name] != old:
          raise ValueError('This setting changed elsewhere. Review the current value and try again.')
    for key, value in changes.items():
      section, name = key.split('.', 1)
      if key == 'wallpaper.folder' and isinstance(value, str):
        value = value.replace('\\ ', ' ')
        home = str(Path.home())
        if value == home or value.startswith(home + '/'):
          value = '~' + value[len(home):]
      data[section][name] = value
    validate(data)
    atomic_write(PREFERENCES, json.dumps(data, indent=2, ensure_ascii=False) + '\n')
  return data


def run(*args):
  result = subprocess.run(args, capture_output=True, text=True, timeout=15)
  if result.returncode:
    raise RuntimeError(f"{args[0]}: {(result.stderr or result.stdout).strip() or 'command failed'}")


def night_config(data):
  d = data['display']
  path = CACHE / 'gammastep.ini'
  atomic_write(path, f"[general]\ntemp-day={d['dayTemperature']}\ntemp-night={d['nightTemperature']}\nlocation-provider=manual\n[manual]\nlat={d['latitude']}\nlon={d['longitude']}\n")
  return path


def idle_config(data):
  d = data['idle']
  path = CACHE / 'hypridle.conf'
  text = "general {\n  lock_cmd = u_exit lock\n  inhibit_sleep = 3\n  before_sleep_cmd = u_lock-before-sleep\n  after_sleep_cmd = hyprctl dispatch 'hl.dsp.dpms(true)'\n  ignore_dbus_inhibit = false\n}\n"
  listeners = [(d['dimSeconds'], 'u_backlight dim', 'u_backlight restore'),
    (d['lockSeconds'] - 60, 'u_autolocking warn 60', 'u_autolocking clear-warning'),
    (d['lockSeconds'] - 10, 'u_autolocking warn 10', 'u_autolocking clear-warning'),
    (d['lockSeconds'], 'u_autolocking lock', ''),
    (d['screenOffSeconds'], "hyprctl dispatch 'hl.dsp.dpms(false)'", "hyprctl dispatch 'hl.dsp.dpms(true)'")]
  for seconds, action, resume in listeners:
    if seconds > 0:
      text += f"listener {{\n  timeout = {seconds}\n  on-timeout = {action}\n"
      if resume:
        text += f"  on-resume = {resume}\n"
      text += "}\n"
  atomic_write(path, text)
  return path


def apply(data, section):
  if section not in ('all', 'display', 'input', 'idle'):
    raise ValueError('Unknown apply section')
  session = os.environ.get('XDG_SESSION_TYPE', '')
  if section in ('all', 'display'):
    night_config(data)
    run('systemctl', '--user', 'daemon-reload')
    run('systemctl', '--user', 'try-restart', 'gammastep.service')
  if section in ('all', 'input'):
    d = data['input']
    if session == 'wayland':
      options = {'repeat_delay': d['repeatDelay'], 'repeat_rate': d['repeatRate'],
        'sensitivity': d['sensitivity'], 'accel_profile': d['acceleration'],
        'natural_scroll': d['naturalScroll'], 'touchpad:natural_scroll': d['touchpadNaturalScroll'],
        'touchpad:tap-to-click': d['tapToClick'], 'touchpad:disable_while_typing': d['disableWhileTyping']}
      # Hyprland's option is tap-to-click in hyprctl, tap_to_click in the Lua configuration API.
      for key, value in options.items():
        run('hyprctl', 'keyword', 'input:' + key, str(value).lower())
    elif session == 'x11':
      run('xset', 'r', 'rate', str(d['repeatDelay']), str(d['repeatRate']))
  if section in ('all', 'idle'):
    if session in ('wayland', 'x11'):
      manager = subprocess.run(['systemctl', '--user', 'show-environment'], capture_output=True,
        text=True, check=True, timeout=15).stdout.splitlines()
      session_id = os.environ.get('XDG_SESSION_ID')
      if not session_id or f'XDG_SESSION_ID={session_id}' not in manager:
        raise RuntimeError('Preferences saved, but the graphical session environment is not initialized.')
      # A pending deferred lock belongs to the previous idle period/policy.
      run('u_autolocking', 'clear-warning')
    if session in ('wayland', 'x11'):
      if session == 'wayland':
        idle_config(data)
      run('systemctl', '--user', 'daemon-reload')
      run('systemctl', '--user', 'reset-failed', 'dotfiles-idle.service')
      run('systemctl', '--user', 'restart', 'dotfiles-idle.service')
      run('systemctl', '--user', 'is-active', '--quiet', 'dotfiles-idle.service')
    if session == 'x11':
      run('xset', 'dpms', str(data['idle']['x11ScreenOffSeconds']), '0', '0')


def main():
  import argparse

  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('command', choices=['get', 'describe', 'describe-input', 'apply-x11-input', 'set', 'patch', 'validate', 'apply', 'run-idle', 'run-night-light'])
  parser.add_argument('key', nargs='?')
  parser.add_argument('value', nargs='?')
  args = parser.parse_args()
  data = load()
  if args.command == 'describe-input':
    import x11_input
    print(json.dumps(x11_input.describe()))
  elif args.command == 'apply-x11-input':
    import x11_input
    if os.environ.get('XDG_SESSION_TYPE') != 'x11':
      raise ValueError('X11 input requires an X11 session')
    x11_input.apply(data['input'])
  elif args.command == 'describe':
    print(json.dumps({'data': data, 'fields': SCHEMA['fields']}))
  elif args.command == 'get':
    for key in args.key.split('.') if args.key else []:
      data = data[key]
    print(json.dumps(data, ensure_ascii=False))
  elif args.command in ('set', 'patch'):
    changes = {args.key: json.loads(args.value)} if args.command == 'set' else json.loads(args.key)
    expected = json.loads(args.value) if args.command == 'patch' and args.value else None
    print(json.dumps(update(changes, expected)))
  elif args.command == 'apply':
    apply(data, args.key or 'all')
  elif args.command == 'run-night-light':
    os.execvp('gammastep', ['gammastep', '-c', str(night_config(data))])
  elif args.command == 'run-idle':
    if os.environ.get('XDG_SESSION_TYPE') == 'wayland':
      os.execvp('hypridle', ['hypridle', '-c', str(idle_config(data))])
    if os.environ.get('XDG_SESSION_TYPE') != 'x11':
      raise ValueError('Idle backend requires a graphical session')
    seconds = data['idle']['x11LockSeconds']
    run('xset', 'dpms', str(data['idle']['x11ScreenOffSeconds']), '0', '0')
    os.execvp('xautolock', ['xautolock', '-time', str(seconds // 60), '-locker', 'u_autolocking lock', '-detectsleep', '-corners', '----', '-notify', '10', '-notifier', 'u_autolocking warn 10'])


if __name__ == '__main__':
  try:
    main()
  except (ValueError, KeyError, TypeError, OSError, RuntimeError, subprocess.SubprocessError) as error:
    print(str(error), file=sys.stderr)
    sys.exit(1)
