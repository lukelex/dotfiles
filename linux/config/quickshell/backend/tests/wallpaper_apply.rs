use std::{fs, os::unix::fs::symlink, process::Command};

#[test]
fn apply_daylight_saves_scene_and_switches_mode() {
  let dir = tempfile::tempdir().unwrap();
  let bin = dir.path().join(".local/bin");
  fs::create_dir_all(&bin).unwrap();
  let config = dir.path().join("preferences.json");
  fs::write(&config, r#"{"wallpaper":{"folder":""}}"#).unwrap();
  symlink(qs_backend::settings::home().unwrap().join(".local/bin/dayridge"), bin.join("dayridge")).unwrap();
  let run = |action: &str, scene: &str| {
    Command::new(env!("CARGO_BIN_EXE_qs-wallpaper"))
      .env_clear()
      .env("HOME", dir.path())
      .env("DOTFILES_PREFERENCES", &config)
      .args([action, "", scene, "--summary"])
      .output()
      .unwrap()
  };
  assert!(!run("applyDaylight", "scene:invalid").status.success());
  let state = |action, scene| {
    let output = run(action, scene);
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    serde_json::from_slice::<serde_json::Value>(&output.stdout).unwrap()
  };
  assert_ne!(state("status", "")["mode"], "daylight");
  let applied = state("applyDaylight", "scene:anse");
  assert_eq!(applied["mode"], "daylight");
  assert_eq!(applied["rules"]["daylight"], "scene:anse");
  assert_eq!(state("status", "")["rules"]["daylight"], "scene:anse");
  assert!(state("applyDaylight", "")["rules"]["daylight"].is_null());
}
