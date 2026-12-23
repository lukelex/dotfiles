//! Compare one-shot protocols with their rollback helpers, without a desktop.
use serde_json::{json, Value};
use std::{
  fs,
  io::Write,
  path::Path,
  process::{Command, Stdio},
};

fn compare(home: &Path, mode: &str, input: Value) {
  let helper = match mode {
    "file" | "base64" => "picker-tools.py",
    "keywords" | "zeal" => "picker-zeal.py",
    _ => "picker-data.py",
  };
  let run = |command: &mut Command| {
    let mut child = command
      .arg(mode)
      .env_clear()
      .env("PATH", "/usr/bin:/bin")
      .env("HOME", home)
      .env("XDG_CONFIG_HOME", home)
      .env("XDG_DATA_HOME", home)
      .env("TZ", "UTC")
      .env("LANG", "C.UTF-8")
      .env("GSETTINGS_BACKEND", "memory")
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .spawn()
      .unwrap();
    if !input.is_null() {
      writeln!(child.stdin.take().unwrap(), "{input}").unwrap();
    }
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success(), "{mode}");
    serde_json::from_slice::<Value>(&output.stdout).unwrap()
  };
  let old = run(Command::new("/usr/bin/python3").args(["-B", &format!("../scripts/{helper}")]));
  let new = run(&mut Command::new(if mode == "emoji" {
    env!("CARGO_BIN_EXE_qs-picker")
  } else {
    env!("CARGO_BIN_EXE_qs-lookup")
  }));
  assert_eq!(new, old, "{mode}: {input}");
}

#[test]
fn data() {
  let dir = tempfile::tempdir().unwrap();
  let home = dir.path();
  compare(home, "emoji", Value::Null);
  for text in ["", "right arrow", "em dash", "U+1F680", "U+4E00", "U+D800"] {
    compare(home, "unicode", json!(text));
  }
  for text in [
    "decode !!!",
    "encode 你好",
    "aGVsbG8",
    "decode /w==",
    "decode AA==",
  ] {
    compare(home, "base64", json!(text));
  }
  for text in ["23:30 UTC to Tokyo", "3pm London to UTC", "25:00 Paris"] {
    compare(home, "tz", json!(text));
  }
}

#[test]
fn symbols() {
  let dir = tempfile::tempdir().unwrap();
  let home = dir.path();
  let contents = home.join("Zeal/Zeal/docsets/Test.docset/Contents");
  fs::create_dir_all(contents.join("Resources")).unwrap();
  fs::write(contents.join("Info.plist"),r#"<plist version="1.0"><dict><key>DocSetPlatformFamily</key><string>Test</string></dict></plist>"#).unwrap();
  let db = rusqlite::Connection::open(contents.join("Resources/docSet.dsidx")).unwrap();
  db.execute_batch(
    "CREATE TABLE searchIndex(name TEXT);
    INSERT INTO searchIndex VALUES ('Array.map'),('Array.map!'),('Array.empty?'),('Array.%'),
      ('Array.map'),('ActiveRecord::FinderMethods.find_by');",
  )
  .unwrap();
  drop(db);
  compare(home, "keywords", Value::Null);
  for text in ["arr mp", "arrmp", "Array#map", "ar find_by", "%", "_"] {
    compare(home, "zeal", json!(["test", text]));
  }
}

#[test]
fn paths() {
  if !Path::new("/usr/bin/fd").exists() {
    return;
  }
  let dir = tempfile::tempdir().unwrap();
  let home = dir.path();
  fs::create_dir(home.join("test-folder.pdf")).unwrap();
  for name in [
    "Test #1.txt",
    ".test.txt",
    "test.PDF",
    "test.docx",
    "test.JPG",
    "test.mp3",
    "test.mp4",
    "test-folder.pdf/test #2.txt",
  ] {
    fs::write(home.join(name), "").unwrap();
  }
  compare(home, "file", json!("test"));
  compare(home, "file", json!("~/test-folder.pdf/"));
}
