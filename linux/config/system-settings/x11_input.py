"""Discover and configure Xorg libinput devices without persisting device IDs."""
import re
import os
import subprocess


def command(*args):
  result = subprocess.run(['xinput', *args], capture_output=True, text=True, timeout=5,
    env={**os.environ, 'LC_ALL': 'C'})
  if result.returncode:
    raise RuntimeError(result.stderr.strip() or 'xinput failed')
  return result.stdout


def discover():
  devices = []
  for line in command('list', '--short').splitlines():
    match = re.search(r'id=(\d+)\s+\[slave\s+pointer', line)
    if not match:
      continue
    identifier = match[1]
    try:
      text = command('list-props', identifier)
    except RuntimeError:
      continue  # A device can disappear between enumeration and inspection.
    props = {}
    for prop in text.splitlines():
      parsed = re.match(r'\s+(.+?)\s+\(\d+\):\s*(.*)', prop)
      if parsed:
        props[parsed[1]] = parsed[2]
    if 'libinput Send Events Modes Available' not in props:
      continue
    touchpad = 'libinput Tapping Enabled' in props
    mapping = {
      'touchpadNaturalScroll' if touchpad else 'naturalScroll': 'libinput Natural Scrolling Enabled',
      'tapToClick': 'libinput Tapping Enabled',
      'disableWhileTyping': 'libinput Disable While Typing Enabled',
      'sensitivity': 'libinput Accel Speed',
    }
    supported = {key: prop for key, prop in mapping.items() if prop in props}
    profiles = [value.strip() for value in props.get('libinput Accel Profiles Available', '').split(',')]
    if profiles[:2] == ['1', '1'] and 'libinput Accel Profile Enabled' in props:
      supported['acceleration'] = 'libinput Accel Profile Enabled'
    devices.append(dict(id=identifier, node=props.get('Device Node', ''),
      name=line.split('id=')[0].strip(), settings=supported, profiles=len(profiles)))
  return devices


def describe():
  try:
    devices = discover()
    return dict(devices=devices, keys=sorted({key for device in devices for key in device['settings']}), error='')
  except (OSError, RuntimeError, subprocess.SubprocessError) as error:
    message = 'Install xorg-xinput to configure X11 pointing devices.' if isinstance(error, FileNotFoundError) else str(error)
    return dict(devices=[], keys=[], error=message)


def apply(preferences):
  snapshot = describe()
  if snapshot['error']:
    raise RuntimeError(snapshot['error'])
  for device in snapshot['devices']:
    for key, prop in device['settings'].items():
      value = preferences[key]
      if key == 'acceleration':
        values = ['1' if value == 'adaptive' else '0', '1' if value == 'flat' else '0']
        values += ['0'] * max(0, device['profiles'] - 2)
      else:
        values = [str(int(value)) if isinstance(value, bool) else str(value)]
      command('set-prop', device['id'], prop, *values)


def pointer_changed(devices):
  # XI2.h: XISlavePointer; flags are per device, not per event.
  return any(device.use == 3 and device.flags for device in devices)


def watch():
  # Subscribe only to XI_HierarchyChanged. libXi is already required by xinput.
  import select
  import sys
  from ctypes import (CDLL, POINTER, Structure, Union, byref, c_int, c_ubyte,
                      c_uint, c_ulong, c_void_p)

  class Mask(Structure):
    _fields_ = [('device', c_int), ('length', c_int), ('bits', POINTER(c_ubyte))]

  class Device(Structure):
    _fields_ = [(key, c_int) for key in ('id', 'attachment', 'use', 'enabled', 'flags')]

  # XGenericEventCookie and XIHierarchyEvent share the header through evtype.
  header = [('type', c_int), ('serial', c_ulong), ('sent', c_int), ('display', c_void_p),
            ('extension', c_int), ('evtype', c_int)]

  class Hierarchy(Structure):
    _fields_ = header + [('time', c_ulong), ('flags', c_int), ('count', c_int), ('info', POINTER(Device))]

  class Cookie(Structure):
    _fields_ = header + [('cookie', c_uint), ('data', POINTER(Hierarchy))]

  class Event(Union):
    _fields_ = [('cookie', Cookie), ('pad', c_ulong * 24)]  # XEvent, Xlib.h

  x = CDLL('libX11.so.6')
  xi = CDLL('libXi.so.6')
  x.XOpenDisplay.restype = c_void_p
  x.XDefaultRootWindow.restype = c_ulong
  display = c_void_p(x.XOpenDisplay(None))
  opcode, first, error = c_int(), c_int(), c_int()
  if not display or not x.XQueryExtension(display, b'XInputExtension', byref(opcode), byref(first), byref(error)):
    raise RuntimeError('XInput unavailable')
  major, minor = c_int(2), c_int(0)
  if xi.XIQueryVersion(display, byref(major), byref(minor)) or major.value < 2:
    raise RuntimeError('XInput 2 unavailable')
  hierarchy = 11
  bits = (c_ubyte * 2)(0, 1 << (hierarchy - 8))
  mask = Mask(0, len(bits), bits)  # XIAllDevices
  root = c_ulong(x.XDefaultRootWindow(display))
  if xi.XISelectEvents(display, root, byref(mask), 1):
    raise RuntimeError('Cannot watch XInput devices')
  # A shell crash can close the pipe without terminating the listener. Watch
  # for that even when no further device changes arrive.
  output = sys.stdout.fileno()
  poller = select.poll()
  poller.register(output, 0)  # errors and hangups only
  poller.register(x.XConnectionNumber(display), select.POLLIN)
  event = Event()
  while True:
    if not x.XPending(display):
      if any(fd == output for fd, _ in poller.poll()):
        return
      continue
    x.XNextEvent(display, byref(event))
    cookie = event.cookie
    if cookie.type != 35 or cookie.extension != opcode.value or cookie.evtype != hierarchy:
      continue
    if x.XGetEventData(display, byref(cookie)):
      try:
        change = cookie.data.contents
        if pointer_changed(change.info[:change.count]):
          print('changed', flush=True)
      finally:
        x.XFreeEventData(display, byref(cookie))


if __name__ == '__main__':
  watch()
