"""Play one short, faded test tone on a specific PulseAudio output."""
import math
import os
import struct
import sys


def tone(channel):
  rate = 48000
  frames = rate // 2
  data = bytearray()
  for i in range(frames):
    envelope = min(1, i / 960, (frames - 1 - i) / 960)
    value = round(3200 * envelope * math.sin(2 * math.pi * 440 * i / rate))
    if channel == 'mono':
      data.extend(struct.pack('<h', value))
    else:
      data.extend(struct.pack('<hh', value if channel == 'left' else 0, value if channel == 'right' else 0))
  return data


if __name__ == '__main__':
  device, channel = sys.argv[1:]
  if not device or channel not in ('left', 'right', 'mono'):
    sys.exit(1)
  # Replace the helper so stopping the QML process stops playback too.
  with os.fdopen(os.memfd_create('speaker-test'), 'w+b') as stream:
    stream.write(tone(channel))
    stream.seek(0)
    os.dup2(stream.fileno(), 0)
    os.execlp('pacat', 'pacat', '--playback', '--raw', '--device=' + device,
      '--client-name=Speaker test', '--rate=48000', '--format=s16le', '--latency-msec=40',
      *(['--channels=1'] if channel == 'mono' else
        ['--channels=2', '--channel-map=front-left,front-right', '--no-remix']))
