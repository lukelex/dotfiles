//! Export only schema constants, never the user's preferences. Both readers
//! use the same field order, labels, constraints and explicit reset targets.
use std::{env, fs, path::PathBuf, process::Command};

fn main() {
  let source = "../../system-settings/settings.py";
  println!("cargo:rerun-if-changed={source}");
  let output = Command::new("python3")
    .args([
      "-ISB",
      "-c",
      r#"
import json, runpy, sys
schema = runpy.run_path(sys.argv[1])
fields = []
for row in schema['FIELDS']:
  field = dict(zip(('key','label','kind','values','session'), row))
  if row[0] in schema['RESET_VALUES']:
    field['resetValue'] = schema['RESET_VALUES'][row[0]]
  fields.append(field)
notifications = {}
for key, (kind, values) in schema['NOTIFICATIONS'].items():
  rule = dict(kind=kind.__name__)
  if isinstance(values, range):
    assert values.step == 1
    rule.update(min=values.start, max=values.stop - 1)
  elif values is not None:
    rule['values'] = values
  notifications[key] = rule
def emit(value):
  print(json.dumps(value, ensure_ascii=False, separators=(',', ':')))
sys.stdout.reconfigure(encoding='utf-8')
emit(fields)
emit(dict(fields=[[f['key'], f['kind'], f['values'], 'resetValue' in f] for f in fields],
          notifications=notifications))
"#,
      source,
    ])
    .output()
    .expect("python3 is required to export the settings schema");
  assert!(
    output.status.success(),
    "{}",
    String::from_utf8_lossy(&output.stderr)
  );
  let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
  let text = String::from_utf8(output.stdout).unwrap();
  let (fields, validation) = text.split_once('\n').unwrap();
  fs::write(dir.join("fields.json"), fields).unwrap();
  fs::write(dir.join("schema.json"), validation).unwrap();
}
