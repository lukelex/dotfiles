use super::{checked, home};
use crate::bus::Bus;
use dbus::{
  arg::{PropMap, Variant},
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
  channel::BusType,
};
use qs_backend::{atomic, systemd};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  env, fs, io,
  os::unix::net::UnixStream,
  path::PathBuf,
  process::Command,
  time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const TIMEOUT: Duration = Duration::from_secs(2);
const NOTIFY: &str = "org.freedesktop.Notifications";
const OBJECT: &str = "/org/freedesktop/Notifications";
fn now() -> i64 {
  SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .unwrap_or_default()
    .as_secs() as i64
}
fn state() -> io::Result<PathBuf> {
  Ok(
    env::var_os("XDG_STATE_HOME")
      .filter(|s| !s.is_empty())
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".local/state"))
      .join("dotfiles"),
  )
}
fn id_file() -> PathBuf {
  env::var_os("XDG_RUNTIME_DIR")
    .filter(|s| !s.is_empty())
    .map(PathBuf::from)
    .unwrap_or_else(|| format!("/run/user/{}", rustix::process::getuid().as_raw()).into())
    .join("night-mode-sunset-notification-id")
}
pub(super) fn active(stop: Option<&UnixStream>) -> io::Result<bool> {
  let value = systemd::Manager::connect()
    .and_then(|m| m.active("gammastep.service"))
    .or_else(|_| {
      super::checked_until_closed(
        Command::new("systemctl").args([
          "--user",
          "show",
          "gammastep",
          "--property=ActiveState",
          "--value",
        ]),
        3,
        stop,
      )
    })?;
  Ok(matches!(
    value.as_str(),
    "active" | "activating" | "reloading"
  ))
}
pub fn control(action: &str, stop: Option<&UnixStream>) -> io::Result<()> {
  let enable = match action {
    "on" => true,
    "off" => false,
    "toggle" => !active(stop)?,
    _ => return Err(io::Error::other("Invalid night mode action")),
  };
  if enable {
    if !super::actions::installed("gammastep") {
      return Err(io::Error::other("Missing gammastep"));
    }
    systemd::service("start", "gammastep", 6, stop)?;
  } else {
    systemd::service("stop", "gammastep", 4, stop)?;
    let _ = super::checked_until_closed(Command::new("gammastep").arg("-x"), 2, stop);
    atomic(
      &state()?.join("night-mode-last-off"),
      &format!("{}\n", now()),
    )?;
  }
  let file = id_file();
  if let Some(id) = fs::read_to_string(&file)
    .ok()
    .and_then(|s| s.trim().parse::<u32>().ok())
  {
    if let Ok(bus) = Connection::new_session() {
      let _: Result<(), _> =
        bus
          .with_proxy(NOTIFY, OBJECT, TIMEOUT)
          .method_call(NOTIFY, "CloseNotification", (id,));
    }
    let _ = fs::remove_file(file);
  }
  Ok(())
}
fn times() -> Option<(i64, i64)> {
  let dir = env::var_os("XDG_CACHE_HOME")
    .filter(|s| !s.is_empty())
    .map(PathBuf::from)
    .unwrap_or(home().ok()?.join(".cache"));
  let data: serde_json::Value =
    serde_json::from_slice(&fs::read(dir.join("weather/current.json")).ok()?).ok()?;
  let rise = data["sys"]["sunrise"].as_f64()?.floor() as i64;
  let set = data["sys"]["sunset"].as_f64()?.floor() as i64;
  (now() < rise || now() >= set).then_some((rise, set))
}
fn locked(bus: &Bus) -> Result<bool, dbus::Error> {
  let id = env::var("XDG_SESSION_ID")
    .ok()
    .filter(|s| !s.is_empty())
    .unwrap_or_else(|| "auto".into());
  let (path,): (dbus::Path<'static>,) = bus
    .0
    .with_proxy("org.freedesktop.login1", "/org/freedesktop/login1", TIMEOUT)
    .method_call("org.freedesktop.login1.Manager", "GetSession", (id,))?;
  bus
    .0
    .with_proxy("org.freedesktop.login1", path, TIMEOUT)
    .get("org.freedesktop.login1.Session", "LockedHint")
}
fn wait_unlock() -> io::Result<()> {
  let login=Bus::connect(BusType::System,&[
    "type='signal',sender='org.freedesktop.login1',member='PropertiesChanged',arg0='org.freedesktop.login1.Session'",
    "type='signal',sender='org.freedesktop.login1',member='Unlock'",
  ]).ok();
  while times().is_some() {
    if let Some(bus) = &login {
      if locked(bus).unwrap_or(false) {
        if !bus.signals()? {
          poll(
            &mut [PollFd::new(bus, PollFlags::IN)],
            Some(&Duration::from_secs(60).try_into().unwrap()),
          )?;
          bus.signals()?;
        }
        continue;
      }
    }
    if checked(Command::new("pidof").args(["hyprlock", "xsecurelock", "i3lock"]), 1).is_err() {
      break;
    }
    std::thread::sleep(Duration::from_secs(5));
  }
  Ok(())
}
fn night_start(rise: i64, set: i64, now: i64) -> i64 {
  if now >= rise {
    return set;
  }
  // Same local clock time on the previous day, including DST transitions.
  let mut tm = std::mem::MaybeUninit::uninit();
  let stamp = set as libc::time_t;
  // SAFETY: localtime_r initializes tm on success, mktime normalizes tm_mday.
  unsafe {
    if libc::localtime_r(&stamp, tm.as_mut_ptr()).is_null() {
      return set;
    }
    let mut tm = tm.assume_init();
    tm.tm_mday -= 1;
    tm.tm_isdst = -1;
    libc::mktime(&mut tm) as i64
  }
}
fn ask() -> io::Result<bool> {
  let bus=Bus::connect(BusType::Session,&[
    "type='signal',sender='org.freedesktop.Notifications',interface='org.freedesktop.Notifications',member='ActionInvoked'",
    "type='signal',sender='org.freedesktop.Notifications',interface='org.freedesktop.Notifications',member='NotificationClosed'",
    "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.Notifications'",
  ])?;
  let icon = home()?.join("dotfiles/linux/config/lucide/svg/moon-star.svg");
  let mut hints = PropMap::new();
  hints.insert(
    "wired-tag".into(),
    Variant(Box::new("night-mode".to_string())),
  );
  let (id,): (u32,) = bus
    .0
    .with_proxy(NOTIFY, OBJECT, TIMEOUT)
    .method_call(
      NOTIFY,
      "Notify",
      (
        "System",
        0u32,
        icon.to_string_lossy().as_ref(),
        "Night mode",
        "It is nighttime. Turn on night mode?",
        vec!["turn-on", "Turn on"],
        hints,
        3300000i32,
      ),
    )
    .map_err(io::Error::other)?;
  let path = id_file();
  atomic(&path, &format!("{id}\n"))?;
  let end = Instant::now() + Duration::from_secs(3300);
  let channel = bus.0.channel();
  let result = 'wait: loop {
    while let Some(msg) = channel.pop_message() {
      if msg.member().as_deref() == Some("NameOwnerChanged")
        && msg.get2::<&str, &str>().1.is_some_and(|v| !v.is_empty())
      {
        break 'wait false;
      }
      if msg.get1::<u32>() != Some(id) {
        continue;
      }
      match msg.member().as_deref() {
        Some("ActionInvoked") => break 'wait msg.get2::<u32, &str>().1 == Some("turn-on"),
        Some("NotificationClosed") => break 'wait false,
        _ => (),
      }
    }
    let left = end.saturating_duration_since(Instant::now());
    if left.is_zero() || channel.read_write(Some(left)).is_err() {
      break false;
    }
  };
  let _ = fs::remove_file(path);
  Ok(result)
}
pub fn offer() -> io::Result<()> {
  if times().is_none() || active(None).unwrap_or(true) {
    return Ok(());
  }
  wait_unlock()?;
  let Some((rise, set)) = times() else {
    return Ok(());
  };
  let dir = state()?;
  let read = |name: &str| {
    fs::read_to_string(dir.join(name))
      .ok()?
      .trim()
      .parse::<i64>()
      .ok()
  };
  let stamp = now();
  let marker = "night-mode-sunset-notified";
  if read(marker) == Some(set)
    || read("night-mode-last-off")
      .is_some_and(|off| (night_start(rise, set, stamp)..=stamp).contains(&off))
    || active(None).unwrap_or(true)
  {
    return Ok(());
  }
  atomic(&dir.join(marker), &format!("{set}\n"))?;
  if ask()? {
    control("on", None)?;
  }
  Ok(())
}
