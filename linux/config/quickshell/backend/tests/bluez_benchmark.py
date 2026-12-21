"""PYTHONPATH=. dbus-run-session -- python3 tests/bluez_benchmark.py OLD NEW"""
import json
import os
import select
import tempfile
from pathlib import Path
from statistics import median
import subprocess
import sys

from gi.repository import GLib
from benchmark import bluez
from notifications import notifications


def notify(binary):
  with tempfile.TemporaryDirectory() as tmp:
    script = Path(tmp) / 'notify-send'
    # Both implementations use the FIFO as a barrier for the last signal.
    fifo = Path(tmp) / 'barrier'
    os.mkfifo(fifo)
    script.write_text('#!/bin/sh\necho "$@" > "$HOME/barrier"\n')
    script.chmod(0o700)
    env = dict(HOME=tmp, PATH=tmp, DBUS_SYSTEM_BUS_ADDRESS=address)
    with notifications(lambda *data: fifo.write_text(data[3]+'\n')) as session, \
         os.fdopen(os.open(fifo, os.O_RDWR), 'rb', buffering=0) as reader, \
         subprocess.Popen([binary, 'helper', 'bluetooth-notify'], env=dict(env,DBUS_SESSION_BUS_ADDRESS=session)) as child:
      def emit(props):
        bus.emit_signal(None, '/org/bluez/hci0/dev_AA', 'org.freedesktop.DBus.Properties',
                        'PropertiesChanged', props)
      def signal(key, value):
        return GLib.Variant('(sa{sv}as)', ('org.bluez.Device1', {key: value}, []))
      def cpu():
        return int(Path(f'/proc/{child.pid}/schedstat').read_text().split()[0])
      try:
        for _ in range(30):
          emit(signal('Connected', GLib.Variant('b', True)))
          if select.select([reader], [], [], .1)[0]:
            reader.readline()
            break
        else:
          raise RuntimeError('notification listener unavailable')
        packet = signal('ManufacturerData', GLib.Variant('a{qv}', {1: GLib.Variant('ay', bytes(64))}))
        start = cpu()
        for _ in range(2000):
          emit(packet)
        emit(signal('Connected', GLib.Variant('b', False)))
        assert select.select([reader], [], [], 5)[0]
        assert b'disconnected' in reader.readline()
        return (cpu() - start) / 1e6
      finally:
        child.terminate()


def measure(binary):
  env = dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=address)
  with subprocess.Popen([binary, 'bluetooth'], env=env, stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE) as child:
    def barrier():
      # Same sender as the signals: Cancel completes after all preceding messages.
      bus.call_sync(agents[-1], '/org/quickshell/BluetoothAgent', 'org.bluez.Agent1',
                    'Cancel', None, None, 0, 5000, None)
      assert json.loads(child.stdout.readline())['event'] == 'prompt'
      return int(Path(f'/proc/{child.pid}/schedstat').read_text().split()[0])

    try:
      assert json.loads(child.stdout.readline())['event'] == 'ready'
      path = '/org/bluez/hci0/dev_AA'
      device = 'org.bluez.Device1'
      bus.emit_signal(None, '/', 'org.freedesktop.DBus.ObjectManager', 'InterfacesAdded',
                      GLib.Variant('(oa{sa{sv}})', (path, {device: {}})))
      samples = []
      for interface, props in [
          ('org.bluez.GattCharacteristic1', {'Value': GLib.Variant('ay', bytes(64))}),
          (device, {'RSSI': GLib.Variant('n', -55), 'ManufacturerData':
                    GLib.Variant('a{qv}', {1: GLib.Variant('ay', bytes(64))})})]:
        signal = GLib.Variant('(sa{sv}as)', (interface, props, []))
        start = barrier()
        for _ in range(2000):
          bus.emit_signal(None, path, 'org.freedesktop.DBus.Properties', 'PropertiesChanged', signal)
        samples.append((barrier() - start) / 1e6)
      return samples
    finally:
      child.stdin.close()
      child.wait(timeout=5)


agents = []
address = os.environ['DBUS_SESSION_BUS_ADDRESS']
bus, loop = bluez(address, agents)
try:
  results = {b: [] for b in sys.argv[1:]}
  for i in range(7):
    for binary in list(results)[::1 if i % 2 == 0 else -1]:
      results[binary].append(measure(binary) + [notify(binary)])
  for binary, samples in results.items():
    print(binary, 'GATT, advertisements, notify (CPU ms)', list(map(median, zip(*samples))))
finally:
  loop.quit()
  bus.close_sync(None)
