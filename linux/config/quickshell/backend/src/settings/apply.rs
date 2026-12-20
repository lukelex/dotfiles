use super::{atomic, home};
use qs_backend::query;
use serde_json::Value;
use std::{env, io, path::PathBuf, process::Command};

fn cache(name: &str, text: &str) -> io::Result<PathBuf> {
  let dir = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".cache"));
  let path = dir.join("dotfiles/settings").join(name);
  atomic(&path, text)?;
  Ok(path)
}
pub(super) fn night(data: &Value) -> io::Result<PathBuf> {
  let d = &data["display"];
  cache(
    "gammastep.ini",
    &format!(
      "[general]\ntemp-day={}\ntemp-night={}\nlocation-provider=manual\n[manual]\nlat={}\nlon={}\n",
      d["dayTemperature"], d["nightTemperature"], d["latitude"], d["longitude"]
    ),
  )
}
fn idle(data: &Value) -> io::Result<PathBuf> {
  let d = &data["idle"];
  let lock = d["lockSeconds"].as_i64().unwrap();
  let mut config=String::from("general {\n  lock_cmd = u_exit lock\n  inhibit_sleep = 3\n  before_sleep_cmd = u_lock-before-sleep\n  after_sleep_cmd = hyprctl dispatch dpms on\n  ignore_dbus_inhibit = false\n}\n");
  for (seconds, action, resume) in [
    (
      d["dimSeconds"].as_i64().unwrap(),
      "u_backlight dim",
      "u_backlight restore",
    ),
    (
      lock - 60,
      "u_autolocking warn 60",
      "u_autolocking clear-warning",
    ),
    (
      lock - 10,
      "u_autolocking warn 10",
      "u_autolocking clear-warning",
    ),
    (lock, "u_autolocking lock", ""),
    (
      d["screenOffSeconds"].as_i64().unwrap(),
      "hyprctl dispatch dpms off",
      "hyprctl dispatch dpms on",
    ),
  ] {
    if seconds <= 0 {
      continue;
    }
    config.push_str(&format!(
      "listener {{\n  timeout = {seconds}\n  on-timeout = {action}\n"
    ));
    if !resume.is_empty() {
      config.push_str(&format!("  on-resume = {resume}\n"));
    }
    config.push_str("}\n");
  }
  cache("hypridle.conf", &config)
}

fn run(args: &[&str]) -> io::Result<String> {
  let output = query::run(Command::new(args[0]).args(&args[1..]), 15, None)?;
  if !output.status.success() {
    return Err(io::Error::other(format!(
      "{}: command failed: {}",
      args[0],
      String::from_utf8_lossy(&output.stderr).trim()
    )));
  }
  Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}
fn dpms(data: &Value) -> io::Result<()> {
  run(&[
    "xset",
    "dpms",
    &data["idle"]["x11ScreenOffSeconds"].to_string(),
    "0",
    "0",
  ])?;
  Ok(())
}
pub(super) fn idle_command(data: &Value) -> io::Result<Command> {
  match env::var("XDG_SESSION_TYPE").as_deref() {
    Ok("wayland") => {
      let mut cmd = Command::new("hypridle");
      cmd.arg("-c").arg(idle(data)?);
      Ok(cmd)
    }
    Ok("x11") => {
      dpms(data)?;
      let minutes = data["idle"]["x11LockSeconds"].as_i64().unwrap() / 60;
      let mut cmd = Command::new("xautolock");
      cmd.args([
        "-time",
        &minutes.to_string(),
        "-locker",
        "u_autolocking lock",
        "-detectsleep",
        "-corners",
        "----",
        "-notify",
        "10",
        "-notifier",
        "u_autolocking warn 10",
      ]);
      Ok(cmd)
    }
    _ => Err(io::Error::other(
      "Idle backend requires a graphical session",
    )),
  }
}
pub(super) fn section(data: &Value, section: &str) -> io::Result<()> {
  if !matches!(section, "all" | "display" | "input" | "idle") {
    return Err(io::Error::other("Unknown apply section"));
  }
  let session = env::var("XDG_SESSION_TYPE").unwrap_or_default();
  if matches!(section, "all" | "display") {
    night(data)?;
    run(&["systemctl", "--user", "daemon-reload"])?;
    run(&["systemctl", "--user", "try-restart", "gammastep.service"])?;
  }
  if matches!(section, "all" | "input") {
    let d = &data["input"];
    if session == "wayland" {
      for (key, name) in [
        ("repeat_delay", "repeatDelay"),
        ("repeat_rate", "repeatRate"),
        ("sensitivity", "sensitivity"),
        ("accel_profile", "acceleration"),
        ("natural_scroll", "naturalScroll"),
        ("touchpad:natural_scroll", "touchpadNaturalScroll"),
        ("touchpad:tap-to-click", "tapToClick"),
        ("touchpad:disable_while_typing", "disableWhileTyping"),
      ] {
        let value = &d[name];
        run(&[
          "hyprctl",
          "keyword",
          &format!("input:{key}"),
          value.as_str().unwrap_or(&value.to_string()),
        ])?;
      }
    } else if session == "x11" {
      run(&[
        "xset",
        "r",
        "rate",
        &d["repeatDelay"].to_string(),
        &d["repeatRate"].to_string(),
      ])?;
    }
  }
  if matches!(section, "all" | "idle") && matches!(session.as_str(), "wayland" | "x11") {
    let id = env::var("XDG_SESSION_ID").unwrap_or_default();
    let expected = format!("XDG_SESSION_ID={id}");
    if id.is_empty()
      || !run(&["systemctl", "--user", "show-environment"])?
        .lines()
        .any(|line| line == expected)
    {
      return Err(io::Error::other(
        "Preferences saved, but the graphical session environment is not initialized.",
      ));
    }
    run(&["u_autolocking", "clear-warning"])?;
    if session == "wayland" {
      idle(data)?;
    }
    run(&["systemctl", "--user", "daemon-reload"])?;
    for action in ["reset-failed", "restart"] {
      run(&["systemctl", "--user", action, "dotfiles-idle.service"])?;
    }
    run(&[
      "systemctl",
      "--user",
      "is-active",
      "--quiet",
      "dotfiles-idle.service",
    ])?;
    if session == "x11" {
      dpms(data)?;
    }
  }
  Ok(())
}
