//! Compile portable metadata without reading anyone's preferences.
use serde_json::{json, Value};
use std::{collections::HashSet, env, fs, path::PathBuf};

fn main() {
  const SOURCE: &str = "../../system-settings/schema.json";
  println!("cargo:rerun-if-changed={SOURCE}");
  let schema: Value = serde_json::from_slice(&fs::read(SOURCE).unwrap()).unwrap();
  let fields = schema["fields"].as_array().unwrap();
  let mut keys = HashSet::new();
  // Long-lived services only need the validation subset.
  let mut rules = Vec::new();
  for field in fields {
    let key = field["key"].as_str().unwrap();
    assert!(keys.insert(key), "duplicate setting: {key}");
    rules.push(json!([
      key,
      field["kind"],
      field["values"],
      field.get("resetValue").is_some()
    ]));
  }
  let validation = json!({"fields": rules, "notifications": schema["notifications"]});
  let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
  fs::write(dir.join("fields.json"), serde_json::to_vec(fields).unwrap()).unwrap();
  fs::write(dir.join("schema.json"), validation.to_string()).unwrap();
}
