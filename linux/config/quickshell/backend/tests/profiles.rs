use serde_json::{json, Value};
use std::{
  fs,
  os::unix::fs::{symlink, PermissionsExt},
  path::Path,
  process::{Command, Output},
};

fn fixture(dir: &Path) -> Vec<u8> {
  let fields: Vec<Value> =
    serde_json::from_str(include_str!(concat!(env!("OUT_DIR"), "/fields.json"))).unwrap();
  let mut data = json!({"version":1, "notifications":{}});
  for field in fields {
    let (section, name) = field["key"].as_str().unwrap().split_once('.').unwrap();
    data[section][name] = match field["kind"].as_str().unwrap() {
      "boolean" => json!(false),
      "text" => json!("private fixture"),
      _ => field["values"][0].clone(),
    };
  }
  for (key, value) in ["lowThreshold", "criticalThreshold", "urgentThreshold"]
    .into_iter()
    .zip([20, 10, 5])
  {
    data["power"][key] = json!(value);
  }
  let bytes = serde_json::to_vec(&data).unwrap();
  fs::write(dir.join("preferences.json"), &bytes).unwrap();
  bytes
}

fn run(dir: &Path, action: &str, keys: &str) -> Output {
  Command::new(env!("CARGO_BIN_EXE_qs-backend"))
    .env_clear()
    .env("HOME", dir)
    .env("XDG_RUNTIME_DIR", dir)
    .env("DOTFILES_PREFERENCES", dir.join("preferences.json"))
    .args(["settings", "profiles", action])
    .arg(format!("file://localhost{}/a%20b.JSON", dir.display()))
    .arg(keys)
    .output()
    .unwrap()
}

#[test]
fn reject_nonlocal_and_malformed_urls() {
  for url in [
    "https://localhost/a.json",
    "file://remote/a.json",
    "file://%2Ftmp/a.json",
    "file:relative.json",
    "file:///bad%xx.json",
  ] {
    assert!(qs_backend::settings::local_file(url).is_err());
  }
}

#[test]
fn private_exclusive_export() {
  let tmp = tempfile::tempdir().unwrap();
  let dir = tmp.path();
  let original = fixture(dir);
  let path = dir.join("a b.JSON");
  for keys in [r#"["audio.volumeStep","weather.city"]"#, "[]", "null"] {
    assert!(!run(dir, "export", keys).status.success());
    assert!(!path.exists());
  }
  let keys = r#"["audio.volumeStep"]"#;
  assert!(run(dir, "export", keys).status.success());
  assert_eq!(
    fs::metadata(&path).unwrap().permissions().mode() & 0o777,
    0o600
  );
  let expected = json!({"format":"dotfiles-settings-v1","values":{"audio.volumeStep":1}});
  assert_eq!(
    serde_json::from_slice::<Value>(&fs::read(&path).unwrap()).unwrap(),
    expected
  );
  assert!(!run(dir, "export", r#"["clock.firstDay"]"#).status.success());
  let preview = run(dir, "preview", "[]");
  assert_eq!(
    serde_json::from_slice::<Value>(&preview.stdout).unwrap(),
    expected["values"]
  );
  fs::remove_file(&path).unwrap();
  symlink("preferences.json", &path).unwrap();
  assert!(!run(dir, "export", keys).status.success());
  assert_eq!(fs::read(dir.join("preferences.json")).unwrap(), original);
  assert_eq!(fs::read_dir(dir).unwrap().count(), 2);
}

#[test]
fn preview_validates_without_applying() {
  let tmp = tempfile::tempdir().unwrap();
  let dir = tmp.path();
  let original = fixture(dir);
  let path = dir.join("a b.JSON");
  for invalid in ["{", r#"{"format":"other","values":{"audio.volumeStep":7}}"#] {
    fs::write(&path, invalid).unwrap();
    assert!(!run(dir, "preview", "[]").status.success());
  }
  for values in [
    json!({}),
    json!({"weather.city":"private"}),
    json!({"clock.firstDay":true}),
    json!({"idle.x11LockSeconds":61}),
    json!({"audio.volumeStep":26}),
  ] {
    fs::write(
      &path,
      json!({"format":"dotfiles-settings-v1","values":values}).to_string(),
    )
    .unwrap();
    let result = run(dir, "preview", "[]");
    assert!(!result.status.success() && result.stdout.is_empty());
  }
  let mut bytes = br#"{"format":"dotfiles-settings-v1","values":{"audio.volumeStep":7}}"#.to_vec();
  bytes.resize(65536, b' ');
  fs::write(&path, &bytes).unwrap();
  assert_eq!(
    run(dir, "preview", "[]").stdout,
    b"{\"audio.volumeStep\":7}\n"
  );
  bytes.push(b' ');
  fs::write(&path, bytes).unwrap();
  assert!(!run(dir, "preview", "[]").status.success());
  assert_eq!(fs::read(dir.join("preferences.json")).unwrap(), original);
}
