"""Run with python3 -B tests/brightness_benchmark.py OLD_BINARY NEW_BINARY."""
import json
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile
import time


def benchmark():
  panel = Path('/sys/class/backlight/test/brightness')
  log = Path('/tmp/calls')
  for helper in [('monitors', 'brightness', 'inc'), ('backlight', 'inc', 'quiet')]:
    samples = {'/old': [], '/new': []}
    for i in range(104):
      for binary in reversed(samples) if i % 2 else samples:
        panel.write_text('50')
        log.write_text('')
        start = time.perf_counter_ns()
        # Use pipe readiness instead of Popen.wait(timeout)'s polling backoff.
        subprocess.run([binary, 'helper', *helper], check=True, stdout=subprocess.PIPE, timeout=12)
        elapsed = (time.perf_counter_ns() - start) / 1e6
        if helper[0] == 'monitors':
          assert log.read_text() == ('s' if binary == '/new' else 'sss') + 'w'
        else:
          assert not log.read_text() and panel.read_text().strip() == '55'
        if i >= 4:
          samples[binary].append(elapsed)
    print(helper[0], 'median ms', {key: median(values) for key, values in samples.items()})
  log.write_text('')
  result = subprocess.run(['/new', 'helper', 'monitors', 'brightness', 'set', '60', 'quiet'],
                          stderr=subprocess.PIPE, timeout=12)
  assert result.returncode and log.read_text() == 'sf', 'failed write must never be replayed'


def isolate(old, new):
  base = Path(__file__).resolve().parents[1]
  with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    connector = root/'sys/class/drm/card0-DP-1'
    connector.mkdir(parents=True)
    (connector/'status').write_text('connected')
    (connector/'edid').write_bytes(bytes([1]) + bytes(127))
    (connector.parent/'i2c-7').mkdir()
    (connector/'ddc').symlink_to('../i2c-7')
    panel = root/'sys/class/backlight/test'
    panel.mkdir(parents=True)
    (panel/'max_brightness').write_text('100')
    prefs = json.loads((base.parent.parent/'system-settings/preferences.json').read_text())
    prefs['display']['brightnessStep'] = 5
    (root/'prefs').write_text(json.dumps(prefs))
    library = root/'libddcutil.so.5'
    subprocess.run(['cc', '-shared', '-fPIC', '-x', 'c', '-o', library, '-'], check=True,
                   text=True, input=r'''
#include <ddcutil_c_api.h>
#include <stdio.h>
static void mark(char c) { FILE *f=fopen("/tmp/calls","a"); fputc(c,f); fclose(f); }
static DDCA_Display_Info_List displays = { .ct=1, .info={{
  .marker="DDIN", .dispno=1, .path.path.i2c_busno=7, .edid_bytes={1}, .dref=(void*)1
}} };
int ddca_get_display_info_list2(bool invalid, DDCA_Display_Info_List **out) {
  mark('s'); *out=&displays; return invalid;
}
int ddca_open_display2(void *ref, bool wait, void **handle) { *handle=ref; return wait; }
int ddca_close_display(void *handle) { return 0; }
int ddca_get_non_table_vcp_value(void *h, unsigned char code, DDCA_Non_Table_Vcp_Value *v) {
  *v=(DDCA_Non_Table_Vcp_Value){3,232,1,244}; return code!=16;
}
int ddca_set_non_table_vcp_value(void *h, unsigned char code, unsigned char hi, unsigned char lo) {
  int level=hi*256+lo; mark(level==550?'w':'f'); return code!=16 || level!=550;
}
''')
    subprocess.run(['bwrap', '--unshare-all', '--die-with-parent', '--ro-bind', '/usr', '/usr',
                    '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/lib', '/lib64',
                    '--dev', '/dev', '--proc', '/proc', '--tmpfs', '/tmp', '--bind', root/'sys', '/sys',
                    '--ro-bind', library, '/tmp/libddcutil.so.5', '--ro-bind', root/'prefs', '/prefs',
                    '--ro-bind', Path(old).resolve(), '/old', '--ro-bind', Path(new).resolve(), '/new',
                    '--ro-bind', Path(__file__).resolve(), '/fixture.py', '--chdir', '/', '--clearenv',
                    '--setenv', 'PATH', '/usr/bin', '--setenv', 'HOME', '/tmp',
                    '--setenv', 'XDG_RUNTIME_DIR', '/tmp', '--setenv', 'LD_LIBRARY_PATH', '/tmp',
                    '--setenv', 'DOTFILES_PREFERENCES', '/prefs',
                    '/usr/bin/python3', '-B', '-c', 'from fixture import benchmark; benchmark()'], check=True)


if __name__ == '__main__':
  isolate(*sys.argv[1:])
