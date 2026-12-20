use super::{checked, home};
use crate::telemetry::{hypr, i3_reply, i3_request};
use serde_json::Value;
use std::{
  fs,
  io::{self, Write},
  process::{Command, Stdio},
};

fn failed() -> io::Error {
  io::Error::other("Window manager request failed")
}
fn i3(command: &str) -> io::Result<()> {
  let reply = i3_reply(&mut i3_request(0, command)?, 0)?;
  if reply
    .as_array()
    .is_some_and(|a| !a.is_empty() && a.iter().all(|v| v["success"] == true))
  {
    Ok(())
  } else {
    Err(failed())
  }
}
const MARK: &str = "__dotfiles_scratch_fullscreen_";
fn focused(node: &Value, inside: bool) -> Option<(u64, bool, bool)> {
  let inside = inside || matches!(node["scratchpad_state"].as_str(), Some("fresh" | "changed"));
  if inside && node["focused"] == true {
    let marked = node["marks"].as_array().is_some_and(|a| {
      a.iter()
        .any(|s| s.as_str().is_some_and(|s| s.starts_with(MARK)))
    });
    return Some((
      node["id"].as_u64()?,
      node["fullscreen_mode"].as_u64().unwrap_or(0) > 0,
      marked,
    ));
  }
  ["nodes", "floating_nodes"].iter().find_map(|key| {
    node[key]
      .as_array()?
      .iter()
      .find_map(|n| focused(n, inside))
  })
}
pub fn scratchpad() -> io::Result<()> {
  let state = || -> io::Result<_> { Ok(focused(&i3_reply(&mut i3_request(4, "")?, 4)?, false)) };
  if let Some((id, full, marked)) = state()? {
    if full {
      i3(&format!("[con_id={id}] mark --add {MARK}{id}"))?;
    } else if marked {
      i3(&format!("[con_id={id}] unmark {MARK}{id}"))?;
    }
    i3("scratchpad show")
  } else {
    i3("scratchpad show")?;
    if let Some((id, _, true)) = state()? {
      i3(&format!("[con_id={id}] fullscreen enable"))?;
    }
    Ok(())
  }
}
fn info(name: &str) -> io::Result<Value> {
  if let Some(value) = hypr(name) {
    return Ok(value);
  }
  let data = checked(
    Command::new("hyprctl")
      .args(name.split_whitespace())
      .arg("-j"),
    2,
  )?;
  Ok(serde_json::from_str(&data)?)
}
fn dispatch(target: &str) -> io::Result<()> {
  if checked(
    Command::new("hyprctl").args(["dispatch", "focuswindow", target]),
    3,
  )? != "ok"
  {
    return Err(failed());
  }
  Ok(())
}
pub fn focus(kind: &str, class: &str) -> io::Result<()> {
  if class.is_empty() || class.contains('"') || class.chars().any(char::is_control) {
    return Err(failed());
  }
  let mut escaped = String::new();
  for c in class.chars() {
    if r"\^$.*+?()[]{}|".contains(c) {
      escaped.push('\\')
    }
    escaped.push(c);
  }
  let teams = kind == "teams";
  if std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some_and(|v| !v.is_empty()) {
    if teams {
      return dispatch("title:^(.*Microsoft Teams.*)$");
    }
    return dispatch(&format!("class:^({escaped})$"));
  }
  if teams {
    return i3(r#"[title="^(?i).*Microsoft Teams.*$"] focus"#);
  }
  i3(&format!(r#"[class="^(?i){escaped}$"] focus"#))
}
pub fn opposite() -> io::Result<()> {
  let current = info("activewindow")?;
  let clients = info("clients")?;
  let target = clients
    .as_array()
    .ok_or_else(failed)?
    .iter()
    .filter(|v| {
      v["workspace"]["id"] == current["workspace"]["id"]
        && v["floating"] != (current["floating"])
        && v["floating"].is_boolean()
    })
    .min_by_key(|v| v["focusHistoryID"].as_i64());
  if let Some(addr) = target.and_then(|v| v["address"].as_str()) {
    dispatch(&format!("address:{addr}"))?;
  }
  Ok(())
}
pub fn layout() -> io::Result<()> {
  let next = match info("getoption general:layout")?["str"].as_str() {
    Some("dwindle") => "master",
    Some("master") => "monocle",
    Some("monocle") => "scrolling",
    _ => "dwindle",
  };
  checked(
    Command::new("hyprctl").args(["keyword", "general:layout", next]),
    3,
  )?;
  let _ = checked(
    Command::new("qs")
      .args(["ipc", "--path"])
      .arg(home()?.join("dotfiles/linux/config/quickshell/shell.qml"))
      .args(["call", "bar", "refreshLayout"]),
    2,
  );
  Ok(())
}

pub fn screenshot(args: &[&str]) -> io::Result<()> {
  let (flag, value) = match args {
    [] | ["region"] => {
      let out = Command::new("slurp")
        .args(["-b", "#ffffff20", "-c", "#00000040"])
        .output()?;
      if !out.status.success() {
        return Err(failed());
      }
      ("-g", String::from_utf8_lossy(&out.stdout).trim().to_owned())
    }
    ["window"] => {
      let w = info("activewindow")?;
      if w["mapped"] != true || w["hidden"] == true {
        return Err(failed());
      }
      let get = |key: &str, i: usize| w[key][i].as_i64().ok_or_else(failed);
      (
        "-g",
        format!(
          "{},{} {}x{}",
          get("at", 0)?,
          get("at", 1)?,
          get("size", 0)?,
          get("size", 1)?
        ),
      )
    }
    ["output"] => {
      let list = info("monitors")?;
      let name = list
        .as_array()
        .and_then(|a| a.iter().find(|v| v["focused"] == true))
        .and_then(|v| v["name"].as_str())
        .ok_or_else(failed)?;
      ("-o", name.to_owned())
    }
    _ => return Err(io::Error::other("Invalid screenshot mode")),
  };
  if value.is_empty() {
    return Err(failed());
  }
  let dir = home()?.join("screenshots");
  fs::create_dir_all(&dir)?;
  let stamp = checked(Command::new("date").arg("+%Y%m%d-%H%M%S-%N"), 2)?;
  let path = dir.join(format!("{stamp}-{}.png", std::process::id()));
  let stage = tempfile::Builder::new().prefix(".edit-").tempdir_in(&dir)?;
  let original = stage.path().join("original.png");
  checked(Command::new("grim").args([flag, &value]).arg(&original), 10)?;
  if original.metadata()?.len() == 0 {
    return Err(io::Error::other("Empty screenshot"));
  }
  fs::copy(&original, &path)?;
  let _ = Command::new("wl-copy")
    .args(["--type", "image/png"])
    .stdin(fs::File::open(&original)?)
    .status();
  let edited = stage.path().join("capture.png");
  if Command::new("satty")
    .arg("--filename")
    .arg(&original)
    .arg("--output-filename")
    .arg(&edited)
    .status()
    .is_ok_and(|s| s.success())
    && edited
      .symlink_metadata()
      .is_ok_and(|m| m.is_file() && m.len() > 0)
  {
    if let Err(e) = fs::rename(edited, &path) {
      eprintln!("Edit failed, original retained: {e}")
    }
  }
  drop(stage);
  let _ = Command::new("play")
    .arg(home()?.join("dotfiles/sounds/camera-shutter.ogg"))
    .args(["vol", "0.35"])
    .stdout(Stdio::null())
    .stderr(Stdio::null())
    .spawn();
  let response = checked(
    Command::new("notify-send")
      .args(["-a", "System", "-i"])
      .arg(home()?.join("dotfiles/linux/config/lucide/svg/camera.svg"))
      .args(["-t", "10000", "-A", "copy=Copy path", "Screenshot saved"])
      .arg(&path),
    12,
  );
  if response.as_deref().is_ok_and(|v| v == "copy") {
    let mut copy = Command::new("wl-copy").stdin(Stdio::piped()).spawn()?;
    copy
      .stdin
      .take()
      .unwrap()
      .write_all(path.as_os_str().as_encoded_bytes())?;
    copy.wait()?;
  }
  Ok(())
}
