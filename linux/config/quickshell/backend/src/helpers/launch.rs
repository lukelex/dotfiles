use super::{checked, home};
use crate::lock;
use qs_backend::atomic;
use std::{
  env, fs,
  io::{self, Write},
  os::unix::process::CommandExt,
  path::PathBuf,
  process::{Command, Stdio},
};

pub fn clipboard() -> io::Result<()> {
  let mut entries = Command::new("cliphist")
    .arg("list")
    .stdout(Stdio::piped())
    .spawn()?;
  let choice = Command::new("u_fuzzel")
    .args([
      "--dmenu",
      "--prompt=clip: ",
      "--placeholder=Search clipboard…",
    ])
    .stdin(entries.stdout.take().unwrap())
    .output();
  let _ = entries.wait();
  let choice = choice?;
  if !choice.status.success() || choice.stdout.is_empty() {
    return Ok(());
  }
  // Decode only the selected entry. Pipe images directly into wl-copy.
  let mut decode = Command::new("cliphist")
    .arg("decode")
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()?;
  let mut input = decode.stdin.take().unwrap();
  let mut copy = Command::new("wl-copy")
    .stdin(decode.stdout.take().unwrap())
    .spawn()?;
  let result = input.write_all(&choice.stdout);
  drop(input);
  let decoded = decode.wait()?;
  let copied = copy.wait()?;
  result?;
  if !decoded.success() || !copied.success() {
    return Err(io::Error::other("Clipboard copy failed"));
  }
  Ok(())
}

pub fn session(op: &str) -> io::Result<()> {
  let action = match op {
    "lock" => return lock::run("client".as_ref()),
    "logout" => {
      return Err(match env::var("XDG_SESSION_DESKTOP").as_deref() {
        Ok("i3" | "i3wm") => Command::new("i3-msg").arg("exit").exec(),
        Ok("Hyprland") => Command::new("hyprctl")
          .args(["dispatch", "exit", "1"])
          .exec(),
        _ => {
          let id = env::var("XDG_SESSION_ID")
            .ok()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "self".into());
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

pub fn fuzzel(args: &[&str]) -> io::Result<()> {
  let file = env::var_os("XDG_STATE_HOME")
    .filter(|s| !s.is_empty())
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".local/state"))
    .join("fuzzel/theme");
  let dir = home()?.join("dotfiles/linux/config/fuzzel/themes");
  let mut theme = fs::read_to_string(&file)
    .unwrap_or_default()
    .trim()
    .to_owned();
  let valid = |s: &str| matches!(s, "slate" | "graphite" | "porcelain");
  if !valid(&theme) {
    theme = "slate".into()
  }
  let launch = |theme: &str| {
    let mut cmd = Command::new("fuzzel");
    cmd.arg(format!("--config={}/{theme}.ini", dir.display()));
    cmd
  };
  if args.first() != Some(&"--theme") {
    return Err(launch(&theme).args(args).exec());
  }
  let mut menu = launch(&theme)
    .args([
      "--dmenu",
      "--only-match",
      "--no-sort",
      &format!("--select={theme}"),
      "--lines=3",
      "--prompt=Theme: ",
      "--placeholder=Choose a launcher theme",
      "--cache=/dev/null",
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()?;
  menu
    .stdin
    .take()
    .unwrap()
    .write_all(b"Slate\nGraphite\nPorcelain\n")?;
  let out = menu.wait_with_output()?;
  let choice = String::from_utf8_lossy(&out.stdout).trim().to_lowercase();
  if !out.status.success() || !valid(&choice) {
    return Ok(());
  }
  atomic(&file, &format!("{choice}\n"))?;
  Err(launch(&choice).exec())
}
