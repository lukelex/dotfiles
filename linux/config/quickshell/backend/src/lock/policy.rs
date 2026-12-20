//! Idle warnings and deferral only. Explicit locking and sleep never enter here.
use super::{signaled, widgets};
use crate::settings::{home, load};
use qs_backend::query;
use rustix::fs::inotify::{self, CreateFlags, WatchFlags};
use serde_json::Value;
use std::{
  env,
  ffi::OsString,
  fs, io,
  os::{fd::OwnedFd, unix::process::CommandExt},
  path::{Path, PathBuf},
  process::Command,
  time::Duration,
};

fn defer(p: &Value, wayland: bool) -> bool {
  if p["deferFullscreen"] != false {
    if !wayland {
      return widgets::read(&["xprop", "-root", "_NET_ACTIVE_WINDOW"])
        .and_then(|s| {
          let id = s.split_whitespace().last()?.strip_prefix("0x")?;
          u32::from_str_radix(id, 16).ok()
        })
        .filter(|id| *id != 0)
        .and_then(|id| widgets::read(&["xprop", "-id", &format!("0x{id:x}"), "_NET_WM_STATE"]))
        .is_some_and(|s| {
          s.split([',', ' ', '\n'])
            .any(|s| s == "_NET_WM_STATE_FULLSCREEN")
        });
    }
    if widgets::hypr("activewindow")
      .and_then(|w| w["fullscreen"].as_u64())
      .is_some_and(|mode| mode != 0)
    {
      return true;
    }
  }
  wayland
    && ((p["deferMicrophone"] != false && widgets::microphone())
      || (p["deferCamera"] != false && widgets::camera()))
}

fn dismiss(linux: &Path) {
  let _ = query::run(
    Command::new("qs")
      .arg("-p")
      .arg(linux.join("config/quickshell/shell.qml"))
      .args(["ipc", "call", "notifications", "dismissTag", "lock-warning"]),
    1,
    None,
  );
}

// Watch the inode, not a PID. Resume removes it and a second request
// atomically replaces it, so neither can signal an unrelated process.
fn cancellation(path: &Path) -> io::Result<OwnedFd> {
  let dir = path.parent().unwrap();
  fs::create_dir_all(dir)?;
  let token = tempfile::NamedTempFile::new_in(dir)?;
  let watch = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
  inotify::add_watch(&watch, token.path(), WatchFlags::DELETE_SELF)?;
  drop(token.persist(path).map_err(|e| e.error)?);
  Ok(watch)
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let linux = home()?.join("dotfiles/linux");
  let pending = env::var_os("XDG_RUNTIME_DIR")
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".cache"))
    .join("autolocking-deferred.pending");
  let wayland = env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland");
  let clear = || {
    let _ = fs::remove_file(&pending);
    dismiss(&linux);
  };
  if args == ["clear-warning"] {
    clear();
    return Ok(());
  }
  let data = load().unwrap_or_default();
  let prefs = &data["idle"];
  match args {
    [action, seconds] if action == "warn" => {
      if wayland && defer(prefs, true) {
        clear();
        return Ok(());
      }
      let seconds = seconds
        .to_string_lossy()
        .parse::<u32>()
        .map_err(io::Error::other)?;
      let result = query::run(
        Command::new("notify-send")
          .args(["-a", "System", "-i"])
          .arg(linux.join("config/lucide/svg/alarm-clock.svg"))
          .args([
            "-h",
            "string:wired-tag:lock-warning",
            "-t",
            "0",
            &format!("Screen will lock in {seconds} seconds"),
          ]),
        2,
        None,
      )?;
      if !result.status.success() {
        return Err(io::Error::other("Lock warning failed"));
      }
      Ok(())
    }
    [action] if action == "lock" => {
      // Register before probing: a resume during a slow query cancels it too.
      // A broken runtime directory must never prevent locking.
      let watch = wayland.then(|| cancellation(&pending).ok()).flatten();
      dismiss(&linux);
      if let Some(fd) = watch {
        while defer(prefs, true) {
          if signaled(&fd, Some(Duration::from_secs(15)))? {
            return Ok(());
          }
        }
        if signaled(&fd, Some(Duration::ZERO))? {
          return Ok(());
        }
      } else if !wayland && defer(prefs, false) {
        return Ok(());
      }
      Err(Command::new("u_exit").arg("lock").exec())
    }
    _ => Err(io::Error::other(
      "Expected warn SECONDS, clear-warning or lock",
    )),
  }
}
