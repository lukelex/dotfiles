"""PYTHONPATH=. dbus-run-session -- python3 tests/lock_media.py [OLD] NEW"""
import os
from pathlib import Path
import resource
from statistics import median
import subprocess
import sys
import tempfile
from gi.repository import Gio, GLib
from benchmark import bluez


def cpu():
  usage = resource.getrusage(resource.RUSAGE_CHILDREN)
  return 1000 * (usage.ru_utime + usage.ru_stime)


def exercise(root, bus):
  env = dict(HOME=str(root), PATH='/usr/bin:/bin',
             DBUS_SYSTEM_BUS_ADDRESS='unix:path=/nonexistent',
             DBUS_SESSION_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
  interface = 'org.mpris.MediaPlayer2.Player'
  xml = f'''<node><interface name="{interface}">
    <property name="CanPlay" type="b" access="read"/>
    <property name="PlaybackStatus" type="s" access="read"/>
    <property name="Metadata" type="a{{sv}}" access="read"/>
  </interface></node>'''
  metadata = {'xesam:title': GLib.Variant('s', 'Test title'),
              'xesam:artist': GLib.Variant('as', ['First', 'Second']),
              'mpris:artUrl': GLib.Variant('s', (root/'art.png').as_uri())}
  def get(conn, sender, path, iface, prop):
    if prop == 'CanPlay':
      return GLib.Variant('b', True)
    if prop == 'PlaybackStatus':
      return GLib.Variant('s', 'Paused')
    return GLib.Variant('a{sv}', metadata)
  bus.register_object('/org/mpris/MediaPlayer2', Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0],
                      None, get, None)
  def register(name):
    bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                  'RequestName', GLib.Variant('(su)', ('org.mpris.MediaPlayer2.'+name, 0)),
                  None, 0, 3000, None)
  register('fixture')
  def read(binary, name='media'):
    return subprocess.check_output([binary, 'session-lock', name], env=env, timeout=5).decode().strip()
  binaries = sys.argv[1:]
  expected = '󰏤 Test title · First, Second'
  for binary in binaries:
    result = read(binary)
    assert result == expected, result
  if len(binaries) > 1:
    results = {b: [] for b in binaries}
    for i in range(7):
      for binary in binaries[::1 if i % 2 == 0 else -1]:
        start = cpu()
        for _ in range(10):
          assert read(binary) == expected
        results[binary].append((cpu() - start) / 10)
    for binary, samples in results.items():
      print(binary, median(samples), 'CPU ms/read')
  env['PATH'] = str(root)
  binary = binaries[-1]
  assert read(binary) == expected
  del metadata['xesam:artist']
  assert read(binary) == '󰏤 Test title'
  (root/'art.png').write_bytes(b'fixture')
  magick = root/'magick'
  magick.write_text('#!/bin/sh\nfor last do :; done\necho converted > "${last#PNG32:}"\n')
  magick.chmod(0o755)
  path = Path(read(binary, 'media-art'))
  assert path.with_suffix('.source').read_text().split(':')[1] == str((root/'art.png').stat().st_ino)
  register('second')
  player = root/'playerctl'
  player.write_text('#!/bin/sh\nprintf "Paused\\037Fallback\\037Artist\\n"\n')
  player.chmod(0o755)
  assert read(binary) == '󰏤 Fallback · Artist'


bus, loop = bluez(os.environ['DBUS_SESSION_BUS_ADDRESS'])
try:
  with tempfile.TemporaryDirectory() as folder:
    exercise(Path(folder), bus)
finally:
  loop.quit()
  bus.close_sync(None)
