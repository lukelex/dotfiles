use super::{atomic, home};
use qs_backend::{
  query,
  systemd::{self, Manager},
};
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
  let binary = gio::glib::shell_quote(env::current_exe()?);
  let binary = binary
    .to_str()
    .ok_or_else(|| io::Error::other("Invalid backend path"))?;
  let on = format!("{binary} helper hypr-dpms on");
  let off = format!("{binary} helper hypr-dpms off");
  let mut config = format!("general {{\n  lock_cmd = u_exit lock\n  inhibit_sleep = 3\n  before_sleep_cmd = u_lock-before-sleep\n  after_sleep_cmd = {on}\n  ignore_dbus_inhibit = false\n}}\n");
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
      off.as_str(),
      on.as_str(),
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
  let seconds = data["idle"]["x11ScreenOffSeconds"].to_string();
  qs_backend::x11_screen::apply(&["dpms", &seconds, "0", "0"], 15, None)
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
fn reload() -> io::Result<()> {
  match Manager::connect() {
    Ok(manager) => manager.reload().map_err(io::Error::other),
    Err(_) => run(&["systemctl", "--user", "daemon-reload"]).map(drop),
  }
}

pub(super) fn section(data: &Value, section: &str) -> io::Result<()> {
  if !matches!(section, "all" | "display" | "input" | "idle") {
    return Err(io::Error::other("Unknown apply section"));
  }
  let session = env::var("XDG_SESSION_TYPE").unwrap_or_default();
  if matches!(section, "all" | "display") {
    night(data)?;
    reload()?;
    systemd::service("try-restart", "gammastep.service", 15, None)?;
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
        let value = value
          .as_str()
          .map(str::to_owned)
          .unwrap_or_else(|| value.to_string());
        qs_backend::hypr::command(&format!("keyword input:{key} {value}"), 15)?;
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
      || !Manager::connect()
        .and_then(|m| m.environment())
        .map(|vars| vars.contains(&expected))
        .or_else(|_| {
          run(&["systemctl", "--user", "show-environment"])
            .map(|vars| vars.lines().any(|line| line == expected))
        })?
    {
      return Err(io::Error::other(
        "Preferences saved, but the graphical session environment is not initialized.",
      ));
    }
    run(&["u_autolocking", "clear-warning"])?;
    if session == "wayland" {
      idle(data)?;
    }
    const IDLE: &str = "dotfiles-idle.service";
    reload()?;
    match Manager::connect() {
      Ok(manager) => manager.reset_failed(IDLE).map_err(io::Error::other)?,
      Err(_) => {
        run(&["systemctl", "--user", "reset-failed", IDLE])?;
      }
    }
    systemd::service("restart", IDLE, 15, None)?;
    match Manager::connect().and_then(|m| m.active(IDLE)) {
      Ok(state) if matches!(state.as_str(), "active" | "reloading" | "refreshing") => (),
      Ok(_) => return Err(io::Error::other("Idle service is not active")),
      Err(_) => {
        run(&["systemctl", "--user", "is-active", "--quiet", IDLE])?;
      }
    }
    if session == "x11" {
      dpms(data)?;
    }
  }
  Ok(())
}
