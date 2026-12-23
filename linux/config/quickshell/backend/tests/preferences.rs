use serde_json::{json, Value};
use std::{
  fs,
  io::Write,
  process::{Command, Stdio},
};

#[test]
fn only_acknowledged_descriptions_reuse_fields_and_unchanged_data() {
  use std::io::{BufRead, BufReader};
  let root = tempfile::tempdir().unwrap();
  let file = root.path().join("preferences.json");
  let original = fs::read("../../system-settings/preferences.json").unwrap();
  fs::write(&file, &original).unwrap();
  let mut child = Command::new(env!("CARGO_BIN_EXE_qs-backend"))
    .arg("serve")
    .env_clear()
    .env("HOME", root.path())
    .env("DOTFILES_PREFERENCES", &file)
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let mut output = BufReader::new(child.stdout.take().unwrap()).lines();
  let mut next = || serde_json::from_str::<Value>(&output.next().unwrap().unwrap()).unwrap();
  assert_eq!(next()["event"], "ready");
  let mut input = child.stdin.take().unwrap();
  for generation in [1, 2] {
    fs::write(&file, &original).unwrap();
    let mut send = |op, id, previous| {
      let msg = json!({"module":"preferences","generation":generation,"op":op,
        "data":{"command":["describe"],"id":id,"previous":previous}});
      writeln!(input, "{msg}").unwrap();
    };
    send("start", 0, 0);
    send("request", 1, 6);
    let data = next();
    assert!(data["data"]["text"]
      .as_str()
      .unwrap()
      .contains("\"fields\""));
    send("request", 2, 1);
    assert_eq!(next()["data"]["unchanged"], true);
    fs::write(&file, b"{}").unwrap();
    send("request", 3, 2);
    assert_ne!(next()["data"]["error"], "");
    fs::write(&file, &original).unwrap();
    send("request", 4, 2);
    assert_eq!(next()["data"]["unchanged"], true);
    let mut edited: Value = serde_json::from_slice(&original).unwrap();
    edited["input"]["repeatRate"] = json!(if edited["input"]["repeatRate"] == 23 {
      24
    } else {
      23
    });
    fs::write(&file, edited.to_string()).unwrap();
    send("request", 5, 4);
    let reply = next();
    let patch: Value = serde_json::from_str(reply["data"]["text"].as_str().unwrap()).unwrap();
    assert_eq!(patch["data"], edited);
    assert_eq!(patch["reuseFields"], true);
    assert!(patch.get("fields").is_none());
    send("request", 6, 3);
    assert!(next()["data"]["text"]
      .as_str()
      .unwrap()
      .contains("\"fields\""));
    send("stop", 0, 0);
    assert_eq!(next()["event"], "stopped");
  }
  drop(input);
  assert!(child.wait().unwrap().success());
}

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
