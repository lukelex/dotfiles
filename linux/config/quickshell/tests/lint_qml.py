"""Run Qt lint with cross-module references restored in Quickshell's type metadata."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def prepare(imports, overlay):
  # --bare keeps qmllint from finding the original modules before this overlay.
  for path in imports.iterdir():
    if path.name != 'Quickshell':
      (overlay / path.name).symlink_to(path)
  shell = overlay / 'Quickshell'
  shutil.copytree(imports / 'Quickshell', shell,
    ignore=shutil.ignore_patterns('*.so', '*.so.*'))
  core = '\n'.join(path.read_text() for path in shell.glob('*.qmltypes'))
  for path in shell.rglob('*.qmltypes'):
    text = path.read_text()
    # The platform plugin provides the concrete PanelWindow at runtime. Qt's
    # registrar describes only its abstract interface. Keep QsWindow abstract.
    if path.parent == shell / '_Window':
      export = 'exports: ["Quickshell._Window/PanelWindow 0.0"]'
      text = text.replace(export + '\n        isCreatable: false', export + '\n        isCreatable: true')
    # Use the exported enum when PopupAnchor's flag type is opaque to Qt.
    if 'isTypeOpaque: true; name: "PopupAdjustment::Flags"' in text:
      text = text.replace('type: "PopupAdjustment::Flags"', 'type: "PopupAdjustment::Enum"')
    # Qt's registrar emits opaque placeholders that shadow core's real types.
    for name in ('PopupAnchor', 'UntypedObjectModel'):
      placeholder = f'Component {{ isTypeOpaque: true; name: "{name}"; accessSemantics: "value" }}'
      if placeholder not in text or f'\n        name: "{name}"\n' not in core:
        continue
      module = path.with_name('qmldir')
      if 'depends Quickshell' not in module.read_text().splitlines():
        module.write_text(module.read_text() + '\ndepends Quickshell\n')
      text = text.replace(placeholder, '')
    # Properties and signals sometimes use short names for namespaced types.
    for qualified in ('qs::network::NetworkDevice', 'qs::network::ConnectionState', 'qs::i3::ipc::I3IpcEvent'):
      if f'name: "{qualified}"' in text:
        short = qualified.split('::')[-1]
        for suffix in ('', '::Enum'):
          text = text.replace(f'type: "{short}{suffix}"', f'type: "{qualified}{suffix}"')
    path.write_text(text)


def main():
  imports = Path(os.environ.get('QT6_QML_DIR', '/usr/lib/qt6/qml'))
  lint = os.environ.get('QMLLINT', '/usr/lib/qt6/bin/qmllint')
  files = sys.argv[1:] or sorted(ROOT.glob('*.qml'))
  with tempfile.TemporaryDirectory() as directory:
    prepare(imports, Path(directory))
    return subprocess.run([lint, '--bare', '--max-warnings', '0', '-I', directory, *files]).returncode


if __name__ == '__main__':
  sys.exit(main())
