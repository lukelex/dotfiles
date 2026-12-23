"""Run inside dbus-run-session with synthetic storage and preferences."""
from gi.repository import Gio, GLib
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile


def receive(process):
  assert select.select([process.stdout], [], [], 4)[0], 'inventory update timed out'
  return json.loads(process.stdout.readline())


bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
def ownership(acquire):
  name = 'org.freedesktop.UDisks2'
  args = GLib.Variant('(su)', (name, 0)) if acquire else GLib.Variant('(s)', (name,))
  reply = bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                        'RequestName' if acquire else 'ReleaseName', args,
                        None, Gio.DBusCallFlags.NONE, 3000, None)
  assert reply.unpack() == (1,)


ownership(True)
with tempfile.TemporaryDirectory() as tmp:
  root = Path(tmp)
  prefs = root / 'preferences.json'
  data = json.loads(Path('../../system-settings/preferences.json').read_text())
  data['storage']['usbAutomount'] = False
  prefs.write_text(json.dumps(data))
  for name, command in [('lsblk', 'echo read >> reads; cat disks'), ('findmnt', 'exit 1')]:
    (root / name).write_text('#!/bin/sh\n' + command + '\n')
    (root / name).chmod(0o755)
  (root / 'disks').write_text('{"blockdevices":[]}')
  env = dict(os.environ, QS_STORAGE_UTIL_LINUX="1", PATH=tmp + ':/usr/bin:/bin', DOTFILES_PREFERENCES=str(prefs),
             DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
  with subprocess.Popen([sys.argv[1], 'usb-storage', 'watch'], cwd=root, env=env,
                        stdout=subprocess.PIPE, bufsize=0) as process:
    try:
      assert receive(process) == {'devices': [], 'fstabMounts': [], 'automount': False}
      (root / 'disks').write_text('{"blockdevices":[{"name":"test","tran":"usb","type":"disk"}]}')
      for _ in range(8):
        bus.emit_signal(None, '/org/freedesktop/UDisks2/block_devices/test',
                        'org.freedesktop.DBus.Properties', 'PropertiesChanged',
                        GLib.Variant('(sa{sv}as)', ('org.freedesktop.UDisks2.Block', {}, [])))
      assert receive(process)['devices'][0]['name'] == 'test'
      data['storage']['usbAutomount'] = True
      replacement = root / 'new'
      replacement.write_text(json.dumps(data))
      replacement.replace(prefs)
      updated = receive(process)
      assert updated['automount'] is True and updated['devices'][0]['name'] == 'test'
      assert not select.select([process.stdout], [], [], 2.7)[0]
      # Startup and the UDisks burst need inventory; the preference edit does not.
      assert len((root / 'reads').read_text().splitlines()) == 2
      (root / 'disks').write_text('{"blockdevices":[]}')
      ownership(False)
      assert receive(process)['devices'] == []
      disk = {'name': 'test', 'tran': 'usb', 'type': 'disk', 'disk-seq': 9007199254740993,
              'children': [{'type': 'part', 'path': '/dev/example1'}]}
      (root / 'disks').write_text(json.dumps({'blockdevices': [disk]}))
      ownership(True)
      assert receive(process)['devices'][0]['volumes'][0]['diskSequence'] == '9007199254740993'
      if '--private-mount' in sys.argv:
        # Only run in the private namespace created by the opt-in Cargo test.
        assert os.readlink('/proc/self/ns/mnt') != os.environ['PARENT_MOUNT_NS']
        point = root / 'fixture'
        point.mkdir()
        (root / 'disks').write_text('{"blockdevices":[]}')
        subprocess.run(['mount', '-t', 'tmpfs', '-o', 'size=64k', 'tmpfs', point], check=True)
        try:
          assert receive(process)['devices'] == []
        finally:
          subprocess.run(['umount', point], check=True)
      process.stdout.close()
      assert process.wait(timeout=3) == 0
    finally:
      if process.poll() is None:
        process.kill()
