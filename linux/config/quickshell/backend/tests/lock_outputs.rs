use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{fs, process::Command};

#[test]
fn lock_reuses_desktop_crops_and_falls_back_for_missing_outputs() {
  let home = tempfile::tempdir().unwrap();
  let root = home.path();
  fs::create_dir_all(root.join(".local/bin")).unwrap();
  std::os::unix::fs::symlink(qs_backend::settings::home().unwrap().join(".local/bin/dayridge"),
    root.join(".local/bin/dayridge")).unwrap();
  let dir = root.join("wallpaper-displays");
  fs::create_dir(&dir).unwrap();
  let image = |path, color| {
    let pix = gdk_pixbuf::Pixbuf::new(gdk_pixbuf::Colorspace::Rgb, false, 8, 64, 64).unwrap();
    pix.fill(color);
    pix.savev(path, "png", &[]).unwrap();
  };
  image(root.join("wallpaper.png"), 0x000000ff);
  let crop = dir.join(format!("{:x}.png", Sha256::digest("DP-1")));
  image(crop.clone(), 0xffffffff);
  image(dir.join("daylight-1.png"), 0x0000ffff);
  fs::write(root.join("prefs"), r#"{"lockScreen":{}}"#).unwrap();
  let layout = json!({"position":"fill","outputs":{"DP-1":"fill"},
    "native":{"DP-2":1,"DP-3":1,"DP-4":2}});
  fs::write(dir.join("layout.json"), layout.to_string()).unwrap();
  let read = || {
    let result = Command::new(env!("CARGO_BIN_EXE_qs-wallpaper"))
      .env("HOME", root)
      .env("XDG_DATA_HOME", root)
      .env("XDG_CACHE_HOME", root.join("cache"))
      .env("DOTFILES_PREFERENCES", root.join("prefs"))
      .args(["lock-frame", "DP-1", "DP-2", "DP-3", "DP-4", "../bad"])
      .output().unwrap();
    assert!(result.status.success(), "{:?}", result.stderr);
    serde_json::from_slice::<Value>(&result.stdout).unwrap()
  };
  let frame = read();
  let outputs = &frame["outputs"];
  assert_eq!(outputs.as_object().unwrap().len(), 3);
  assert_eq!(outputs["DP-1"]["sharp"], json!(crop));
  assert_ne!(outputs["DP-1"]["blur"], frame["blur"]);
  assert_ne!(outputs["DP-1"]["shade"], frame["shade"]);
  assert_eq!(outputs["DP-2"], outputs["DP-3"]);
  fs::remove_file(crop).unwrap();
  let next = read();
  assert!(next["outputs"]["DP-1"].is_null());
  assert_eq!(next["key"], frame["key"]);
}
