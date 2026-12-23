"""Exercise the combined monitor against a private bus and fixture storage."""
from collections import defaultdict, deque
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time

from benchmark import bluez
from gi.repository import Gio, GLib


def notifications(bus):
  name = 'org.freedesktop.Notifications'
  path = '/org/freedesktop/Notifications'
  bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                'RequestName', GLib.Variant('(su)', (name, 0)), None, 0, 3000, None)
  args = ''.join(f'<arg type="{kind}"/>' for kind in ['s','u','s','s','s','as','a{sv}','i'])
  xml = (f'<node><interface name="{name}"><method name="Notify">{args}'
         '<arg type="u" direction="out"/></method></interface></node>')
  calls = []

  def notify(conn, sender, obj, iface, method, params, invocation):
    calls.append(params.unpack())
    key = len(calls)
    invocation.return_value(GLib.Variant('(u)', (key,)))
    if key == 4:
      # Complete out of order, then deliver the redundant close emitted after an action.
      for native_id, action in [(4, 'settings'), (3, 'switch')]:
        bus.emit_signal(None, path, name, 'ActionInvoked', GLib.Variant('(us)', (native_id, action)))
        bus.emit_signal(None, path, name, 'NotificationClosed', GLib.Variant('(uu)', (native_id, 2)))
    elif key == 5:
      bus.emit_signal(None, path, name, 'NotificationClosed', GLib.Variant('(uu)', (key, 2)))

  bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], notify, None, None)
  return calls


def exercise(child, gate, root):
  pending = defaultdict(deque)

  def send(module, op, generation=1, data=None):
    frame = dict(module=module, op=op, generation=generation, data=data)
    child.stdin.write(json.dumps(frame).encode() + b'\n')

  def receive(module, event, generation=1):
    deadline = time.monotonic() + 5
    while not pending[module]:
      remaining = deadline - time.monotonic()
      assert remaining > 0 and select.select([child.stdout], [], [], remaining)[0], module
      frame = json.loads(child.stdout.readline())
      pending[frame.get('module')].append(frame)
    frame = pending[module].popleft()
    assert frame['event'] == event, (module, frame['event'])
    if module:
      assert frame['generation'] == generation
    return frame.get('data')

  receive(None, 'ready')
  calls = notifications(bus)
  send('notices', 'start')
  for i, kind in enumerate(['bluetooth', 'keyboard', 'suggestion', 'failure', 'suggestion']):
    send('notices', 'request', data=dict(id=i+20, kind=kind, title='Title', body='Message', target='Cafe'))
  assert receive('notices', 'data') == dict(id=23, action='settings')
  assert receive('notices', 'data') == dict(id=22, action='switch')
  assert receive('notices', 'data') == dict(id=24, action='')
  assert calls[0][6]['urgency'] == 2 and calls[1][0] == 'KMonad'
  assert calls[2][5] == ['switch', 'Switch to Cafe', 'stay', 'Keep current Wi-Fi']
  assert calls[2][7] == 0 and calls[3][7] == 15000
  send('notices', 'stop')
  receive('notices', 'stopped')
  send('wallpaper-preview', 'start')
  picture = root / 'test image.png'
  picture.write_bytes(b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR' + (640).to_bytes(4, 'big')
                      + (480).to_bytes(4, 'big') + bytes(40))
  for index, expected in enumerate(([640, 480], None)):
    send('wallpaper-preview', 'request', data=dict(id=index, path=str(picture)))
    assert receive('wallpaper-preview', 'data') == dict(id=index, size=expected)
    picture.write_bytes(b'invalid')
  send('wallpaper-preview', 'stop')
  receive('wallpaper-preview', 'stopped')
  # Reopening the panel starts a fresh baseline, even on the same device.
  for generation in (1, 2):
    send('traffic', 'start', generation)
    assert receive('traffic', 'data', generation) == {}
    send('traffic', 'stop', generation)
    receive('traffic', 'stopped', generation)
  child.stdin.write(b'not-json\n')
  receive(None, 'invalid')
  send('webcam', 'start')
  send('usb-storage', 'start')
  send('x11-input', 'start')
  send('bluetooth', 'start')
  receive('x11-input', 'failed')
  assert receive('bluetooth', 'data')['event'] == 'ready'
  # Discard the whole overlong line, including a valid-looking command suffix.
  child.stdin.write(b' ' * 65537 + b'{"module":"bluetooth","op":"stop","generation":1}\n')
  receive(None, 'invalid')
  send('bluetooth', 'request', data={'action': 'scan', 'id': 10})
  result = receive('bluetooth', 'data')
  assert result['id'] == 10 and 'No powered' in result['error']
  assert receive('bluetooth', 'data')['active'] is False
  send('bluetooth', 'start', 2)
  receive('bluetooth', 'rejected', 2)
  # A blocked inventory must not block the watchdog or other module requests.
  assert isinstance(receive('webcam', 'data'), list)
  assert isinstance(receive('webcam', 'data'), list)
  assert not pending['usb-storage']
  os.write(gate, b'continue\n')
  initial = receive('usb-storage', 'data')
  disk = initial['devices'][0]
  prefs = root / 'prefs'
  data = json.loads(prefs.read_text())
  data['storage']['usbAutomount'] = not initial['automount']
  (root / 'next').write_text(json.dumps(data))
  (root / 'next').replace(prefs)
  assert receive('usb-storage', 'data') == dict(initial, automount=not initial['automount'])
  assert (root / 'inventory').read_text().splitlines() == ['lsblk', 'findmnt', 'findmnt']
  volume = disk['volumes'][0]
  action = dict(action='mount', path=volume['path'], identity=volume['diskSequence'], id=1)
  send('usb-storage', 'request', data=action)
  assert receive('usb-storage', 'data')['error'] == ''
  assert receive('usb-storage', 'data')['devices'][0] == disk
  for invalid in (action, dict(action, id=2, identity='999')):
    send('usb-storage', 'request', data=invalid)
    assert receive('usb-storage', 'data')['error']
    assert receive('usb-storage', 'data')['devices'][0] == disk
  assert (root / 'calls').read_text().splitlines() == ['mount --block-device /dev/example1']
  send('usb-storage', 'stop')
  receive('usb-storage', 'stopped')
  descriptors = Path(f'/proc/{child.pid}/fd')
  baseline = len(list(descriptors.iterdir()))
  for generation in range(2, 12):
    send('usb-storage', 'start', generation)
    snapshot = receive('usb-storage', 'data', generation)
    mount = snapshot['fstabMounts'][0]
    if generation == 2:
      assert mount['mountId'] == '42'
      for index, identity in enumerate(['41', '42'], 1):
        send('usb-storage', 'request', generation, dict(
          action='unmount-fstab', path=mount['target'], identity=identity, id=index))
        result = receive('usb-storage', 'data', generation)
        assert bool(result['error']) == (identity == '41')
        assert receive('usb-storage', 'data', generation) == snapshot
      assert (root / 'unmounts').read_text().splitlines() == ['-- /mnt/fixture']
    send('usb-storage', 'stop', generation)
    receive('usb-storage', 'stopped', generation)
  assert len(list(descriptors.iterdir())) <= baseline + 1
  send('bluetooth', 'stop')
  assert receive('bluetooth', 'data')['event'] == 'scan'
  receive('bluetooth', 'stopped')
  send('bluetooth', 'start', 2)
  assert receive('bluetooth', 'data', 2)['event'] == 'ready'
  send('bluetooth', 'request', 1, {'action': 'shutdown'})
  receive('bluetooth', 'rejected', 1)
  send('bluetooth', 'stop', 1)
  receive('bluetooth', 'rejected', 1)
  send('bluetooth', 'request', 2, {'action': 'connect', 'id': 11, 'path': '/gone'})
  assert receive('bluetooth', 'data', 2)['id'] == 11
  child.stdin.close()
  assert child.wait(timeout=4) == 0
  assert child.stderr.read() == b''


address = os.environ['DBUS_SESSION_BUS_ADDRESS']
bus, loop = bluez(address)
try:
  with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    os.mkfifo(root / 'release')
    gate = os.open(root / 'release', os.O_RDWR | os.O_NONBLOCK)
    disks = {'blockdevices': [{'type': 'disk', 'tran': 'usb', 'disk-seq': 17, 'path': '/dev/example',
                               'children': [{'type': 'part', 'path': '/dev/example1'}]}]}
    (root / 'disks').write_text(json.dumps(disks))
    for name, body in [('lsblk', 'if [ ! -e opened ]; then read -r line < release; touch opened; fi\ncat disks'),
                       ('findmnt', '''echo '{"filesystems":[{"target":"/mnt/fixture","fstype":"ext4","id":42}]}' '''),
                       ('umount', 'echo "$@" >> unmounts'), ('udisksctl', 'echo "$@" >> calls')]:
      trace = f'echo {name} >> inventory\n' if name in ('lsblk', 'findmnt') else ''
      (root / name).write_text('#!/bin/sh\n' + trace + body + '\n')
      (root / name).chmod(0o755)
    (root / 'prefs').write_bytes(Path('../../system-settings/preferences.json').read_bytes())
    env = dict(os.environ, QS_STORAGE_UTIL_LINUX="1", PATH=directory + ':/usr/bin:/bin',
               DBUS_SYSTEM_BUS_ADDRESS=address, XDG_SESSION_TYPE='wayland',
               DOTFILES_PREFERENCES=str(root / 'prefs'))
    with subprocess.Popen([sys.argv[1], 'serve'], cwd=root, env=env, bufsize=0,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
      try:
        exercise(child, gate, root)
      finally:
        os.close(gate)
        if child.poll() is None:
          child.kill()
finally:
  loop.quit()
  bus.close_sync(None)
