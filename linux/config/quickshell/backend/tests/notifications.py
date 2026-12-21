"""An isolated notification server. Never claim a name on the inherited bus."""
from contextlib import contextmanager
import os
from pathlib import Path
import subprocess
import sys
import threading

from gi.repository import Gio, GLib


@contextmanager
def notifications(record):
  name = 'org.freedesktop.Notifications'
  path = '/org/freedesktop/Notifications'
  xml = (f'<node><interface name="{name}"><method name="Notify">' +
         ''.join(f'<arg type="{t}"/>' for t in ['s','u','s','s','s','as','a{sv}','i']) +
         '<arg type="u" direction="out"/></method></interface></node>')

  def call(bus, sender, path, interface, method, params, invocation):
    data = params.unpack()
    record(*data)
    invocation.return_value(GLib.Variant('(u)', (37,)))
    if data[5]:
      def emit(member, signature, *args):
        bus.emit_signal(None, path, interface, member, GLib.Variant(signature, args))
      emit('ActionInvoked', '(us)', 38, data[5][0])
      emit('ActionInvoked', '(us)', 37, 'unknown')
      if data[3] == 'Dismiss':
        emit('NotificationClosed', '(uu)', 37, 2)
      elif data[3] != 'Timeout':
        emit('ActionInvoked', '(us)', 37, data[5][-2])

  with subprocess.Popen(['dbus-daemon','--session','--nofork','--print-address=1'],
                        stdout=subprocess.PIPE, text=True) as daemon:
    try:
      address = daemon.stdout.readline().strip()
      flags = Gio.DBusConnectionFlags
      bus = Gio.DBusConnection.new_for_address_sync(address, flags.AUTHENTICATION_CLIENT |
            flags.MESSAGE_BUS_CONNECTION, None, None)
      bus.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                    'RequestName', GLib.Variant('(su)', (name, 0)), None, 0, 3000, None)
      context = GLib.MainContext.new()
      context.push_thread_default()
      bus.register_object(path, Gio.DBusNodeInfo.new_for_xml(xml).interfaces[0], call, None, None)
      context.pop_thread_default()
      loop = GLib.MainLoop.new(context, False)
      thread = threading.Thread(target=loop.run, daemon=True)
      thread.start()
      try:
        yield address
      finally:
        loop.quit()
        thread.join(2)
        bus.close_sync(None)
    finally:
      daemon.terminate()


if __name__ == '__main__':
  def battery(app, replaces, icon, summary, body, actions, hints, expiry):
    assert replaces == 0 and not actions and type(hints['value']) is int
    if hints['wired-tag'] == 'battery-critical':
      assert hints['urgency'] == 2 and expiry == 86400000
    with (Path.home()/'actions').open('a') as log:
      print('Notify', summary, body, sep='\n', file=log)

  with notifications(battery) as address:
    env = dict(os.environ, DBUS_SESSION_BUS_ADDRESS=address, DBUS_SYSTEM_BUS_ADDRESS=address)
    sys.exit(subprocess.run(sys.argv[1:], env=env, timeout=8).returncode)
