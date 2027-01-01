use super::{checked, home};
use crate::lock;
use std::{
  env, io,
  os::unix::process::CommandExt,
  process::{Command, Stdio},
};

pub fn session(op: &str) -> io::Result<()> {
  let action = match op {
    "lock" => return lock::run("client".as_ref()),
    "switch-user" => return qs_backend::systemd::switch_user(|| lock::run("ready".as_ref())),
    "logout" => {
      return Err(match env::var("XDG_SESSION_DESKTOP").as_deref() {
        Ok("i3" | "i3wm") => Command::new("i3-msg").arg("exit").exec(),
        Ok("Hyprland") => return qs_backend::hypr::command("dispatch hl.dsp.exit()", 3),
        _ => {
          let id = env::var("XDG_SESSION_ID")
            .ok()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "self".into());
          if let Some(result) = qs_backend::systemd::terminate_session(&id) {
            return result;
          }
          Command::new("loginctl")
            .args(["terminate-session", &id])
            .exec()
        }
      })
    }
    "sleep" | "suspend" | "hibernate" => {
      // The lock owner runs UI cleanup too. Preserve the explicit request's
      // best-effort cleanup even when joining an already active lock.
      let path = home()?.join("dotfiles/linux/config/quickshell/shell.qml");
      for cmd in [
        Command::new("timeout").args(["-k", "0.2", "1", "u_music", "pause"]),
        Command::new("timeout")
          .args(["-k", "0.2", "1", "qs", "-p"])
          .arg(path)
          .args(["ipc", "call", "notifications", "clearVisible"]),
      ] {
        let _ = cmd
          .stdin(Stdio::null())
          .stdout(Stdio::null())
          .stderr(Stdio::null())
          .spawn();
      }
      lock::run("ready".as_ref())?;
      if op == "hibernate" {
        "hibernate"
      } else {
        "suspend"
      }
    }
    "reboot" | "reset" => "reboot",
    "shutdown" | "poweroff" => "poweroff",
    _ => return Err(io::Error::other("Invalid session command")),
  };
  Err(Command::new("systemctl").arg(action).exec())
}

pub fn settings(args: &[&str]) -> io::Result<()> {
  let (action, value) = match args {
    [] | ["open"] | ["open", ""] => ("open", "system".into()),
    ["open", value] => ("open", value.to_string()),
    ["search", words @ ..] if !words.join(" ").is_empty() => ("search", words.join(" ")),
    ["-h" | "--help"] => {
      println!("Usage: u_settings [open [page|preference.key] | search words...]");
      return Ok(());
    }
    _ => return Err(io::Error::other("Invalid settings command")),
  };
  let result = checked(
    Command::new("qs")
      .arg("-p")
      .arg(home()?.join("dotfiles/linux/config/quickshell/shell.qml"))
      .args(["ipc", "call", "settings", action, &value]),
    5,
  )?;
  if result != "ok" {
    return Err(io::Error::other(result));
  }
  Ok(())
}
