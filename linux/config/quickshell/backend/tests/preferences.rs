use serde_json::{json, Value};
use std::{
  fs,
  io::Write,
  process::{Command, Stdio},
};

#[test]
fn resident_edits_are_guarded_atomic_and_recover_after_errors() {
  let root = tempfile::tempdir().unwrap();
  let file = root.path().join("preferences.json");
  fs::copy("../../system-settings/preferences.json", &file).unwrap();
  let mut child = Command::new(env!("CARGO_BIN_EXE_qs-backend"))
    .arg("serve")
    .env_clear()
    .env("HOME", root.path())
    .env("XDG_RUNTIME_DIR", root.path())
    .env("DOTFILES_PREFERENCES", &file)
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let mut input = child.stdin.take().unwrap();
  writeln!(
    input,
    r#"{{"module":"preferences","generation":1,"op":"start"}}"#
  )
  .unwrap();
  let url = format!("file://{}/profile.json", root.path().display());
  let commands = [
    json!(["describe"]),
    json!(["patch", r#"{"input.repeatRate":23}"#]),
    json!([
      "patch",
      r#"{"input.repeatRate":21}"#,
      r#"{"input.repeatRate":22}"#
    ]),
    json!(["patch", r#"{"input.repeatRate":20,"input.repeatDelay":-1}"#]),
    json!(["run-idle"]),
    json!(["describe-input"]),
    json!(["describe"]),
    json!(["profiles", "export", url, r#"["input.repeatRate"]"#]),
    json!(["profiles", "preview", url, "[]"]),
    json!(["profiles", "export", url, r#"["input.repeatRate"]"#]),
  ];
  for (id, command) in commands.iter().enumerate() {
    let frame = json!({"module":"preferences","generation":1,"op":"request","data":{"id":id,"command":command}});
    writeln!(input, "{frame}").unwrap();
  }
  drop(input);
  let output = child.wait_with_output().unwrap();
  assert!(output.status.success());
  let replies: Vec<_> = serde_json::Deserializer::from_slice(&output.stdout)
    .into_iter::<Value>()
    .map(Result::unwrap)
    .filter(|frame| frame["event"] == "data")
    .map(|frame| frame["data"].clone())
    .collect();
  assert_eq!(replies.len(), commands.len());
  for (id, reply) in replies.iter().enumerate() {
    assert_eq!(reply["id"], id);
    assert_eq!(reply["error"] == "", matches!(id, 0 | 1 | 6..=8), "{reply}");
  }
  assert_eq!(replies[8]["text"], r#"{"input.repeatRate":23}"#);
  assert!(replies[2]["error"]
    .as_str()
    .unwrap()
    .contains("changed elsewhere"));
  let snapshot: Value = serde_json::from_str(replies[6]["text"].as_str().unwrap()).unwrap();
  assert!(!snapshot["fields"].as_array().unwrap().is_empty());
  assert_eq!(snapshot["data"]["input"]["repeatRate"], 23);
  assert_eq!(
    snapshot["data"],
    serde_json::from_slice::<Value>(&fs::read(file).unwrap()).unwrap()
  );
}
