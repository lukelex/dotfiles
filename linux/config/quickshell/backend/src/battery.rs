//! The triggering UPower sample comes from Quickshell. Use the same discharge
//! markers as scripts/battery so switching owners doesn't repeat warnings.
use dbus::blocking::Connection;
use qs_backend::query;
use std::{
  env, ffi::OsString, fs, io, os::unix::net::UnixStream, path::PathBuf, process::Command,
  time::Duration,
};

fn owner() -> bool {
  qs_backend::system_read(profiles_owner).unwrap_or(false)
}
fn profiles_owner(bus: &Connection) -> bool {
  let result: Result<(bool,), _> = bus
    .with_proxy(
      "org.freedesktop.DBus",
      "/org/freedesktop/DBus",
      Duration::from_secs(1),
    )
    .method_call(
      "org.freedesktop.DBus",
      "NameHasOwner",
      ("org.freedesktop.UPower.PowerProfiles",),
    );
  matches!(result, Ok((true,)))
}
fn read(cmd: &str, arg: &str, stop: Option<&UnixStream>) -> Option<String> {
  let out = query::run(Command::new(cmd).arg(arg), 3, stop).ok()?;
  out
    .status
    .success()
    .then(|| String::from_utf8_lossy(&out.stdout).trim().to_owned())
}
fn can_lower(stop: Option<&UnixStream>) -> bool {
  if owner() {
    return matches!(
      read("powerprofilesctl", "get", stop).as_deref(),
      Some("performance" | "balanced")
    );
  }
  let Some(current) = read("u_performance-profile", "get", stop) else {
    return false;
  };
  read("u_performance-profile", "list", stop)
    .is_some_and(|list| list.lines().skip_while(|v| *v != current).nth(1).is_some())
}
fn lower(stop: Option<&UnixStream>) -> io::Result<()> {
  let mut cmd = if owner() {
    let target = match read("powerprofilesctl", "get", stop).as_deref() {
      Some("performance") => "balanced",
      Some("balanced") => "power-saver",
      _ => return Err(io::Error::other("No lower power profile available")),
    };
    let mut cmd = Command::new("powerprofilesctl");
    cmd.args(["set", target]);
    cmd
  } else {
    let mut cmd = Command::new("u_performance-profile");
    cmd.arg("prev");
    cmd
  };
  if !query::run(&mut cmd, 5, stop)?.status.success() {
    return Err(io::Error::other("Could not lower power profile"));
  }
  Ok(())
}
fn notify(
  stop: Option<&UnixStream>,
  charge: u32,
  tag: &str,
  icon: &str,
  title: &str,
  body: &str,
) -> io::Result<()> {
  let app = if matches!(tag, "battery" | "battery-charging") {
    "Power connection"
  } else {
    "System"
  };
  let mut notice = qs_backend::notify::Notice::new(app, title);
  notice.body = body;
  notice.icon = PathBuf::from(env::var_os("HOME").ok_or_else(|| io::Error::other("Missing HOME"))?)
    .join("dotfiles/linux/config/lucide/svg")
    .join(format!("battery{icon}.svg"))
    .to_string_lossy()
    .into_owned();
  notice.tag(tag);
  notice.hint("value", charge as i32);
  if tag == "battery-critical" {
    notice.expiry = 86400000;
    notice.hint("urgency", 2u8);
  }
  if tag == "battery-low" && can_lower(stop) {
    notice.hint("x-power-profile-can-lower", true);
  }
  notice.send(5)?;
  Ok(())
}
fn percentage(raw: &str) -> io::Result<u32> {
  let (whole, decimal) = raw.split_once('.').unwrap_or((raw, "0"));
  let valid = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
  if valid(whole) && valid(decimal) && (whole == "0" || !whole.starts_with('0')) {
    if let Ok(n) = whole.parse::<u32>() {
      if n < 100 || (n == 100 && decimal.bytes().all(|b| b == b'0')) {
        return Ok(n);
      }
    }
  }
  Err(io::Error::other("Invalid battery reading"))
}
fn warn(stop: Option<&UnixStream>, state: &str, raw: &str) -> io::Result<()> {
  let cache = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .or_else(|| env::var_os("HOME").map(|p| PathBuf::from(p).join(".cache")))
    .ok_or_else(|| io::Error::other("Missing cache directory"))?;
  let low = cache.join("battery-low-notified");
  let critical = cache.join("battery-critical-notified");
  let reset = || -> io::Result<()> {
    if low.try_exists()? {
      fs::remove_file(&low)?;
    }
    if critical.try_exists()? {
      fs::remove_dir_all(&critical)?;
    }
    Ok(())
  };
  match state {
    "charging" | "fully-charged" | "pending-charge" => return reset(),
    "discharging" => {}
    _ => return Ok(()),
  }
  let charge = percentage(raw)?;
  let prefs = crate::settings::load()?;
  let power = &prefs["power"];
  let threshold = |level: &str| power[format!("{level}Threshold")].as_u64().unwrap() as u32;
  if charge > threshold("low") {
    return reset();
  }
  if charge > threshold("critical") {
    if power["lowWarningEnabled"] == true && !low.try_exists()? {
      fs::create_dir_all(cache)?;
      notify(
        stop,
        charge,
        "battery-low",
        "-low",
        "Battery low",
        &format!("{charge}% remaining"),
      )?;
      fs::write(low, "")?;
    }
  } else {
    for level in ["critical", "urgent", "final"] {
      let marker = critical.join(threshold(level).to_string());
      if power[format!("{level}WarningEnabled")] == true
        && charge <= threshold(level)
        && !marker.try_exists()?
      {
        fs::create_dir_all(&critical)?;
        notify(
          stop,
          charge,
          "battery-critical",
          "-warning",
          "Battery critical",
          &format!("{charge}% remaining - plug in now"),
        )?;
        fs::write(marker, "")?;
      }
    }
  }
  Ok(())
}
pub fn run(args: &[OsString]) -> io::Result<()> {
  let args = args
    .iter()
    .map(|s| s.to_str().unwrap_or(""))
    .collect::<Vec<_>>();
  match args.as_slice() {
    ["profiles"] => {
      println!("{}", owner());
      Ok(())
    }
    rest => action(rest, None),
  }
}

pub fn action(args: &[&str], stop: Option<&UnixStream>) -> io::Result<()> {
  match args {
    ["lower-profile"] => lower(stop),
    ["warn", state, raw] => warn(stop, state, raw),
    ["power", "unplugged", raw, ..] => {
      let charge = percentage(raw)?;
      let icon = match charge {
        0..=14 => "-warning",
        15..=39 => "-low",
        40..=64 => "-medium",
        65..=89 => "-high",
        _ => "-full",
      };
      notify(
        stop,
        charge,
        "battery",
        icon,
        "Running on battery",
        &format!("{charge}% remaining"),
      )
    }
    ["power", "plugged", raw, state] => {
      let charge = percentage(raw)?;
      let (icon, title, body) = match *state {
        "fully-charged" => (
          "-full",
          "Power connected",
          "Battery already fully charged".to_owned(),
        ),
        "pending-charge" => (
          "",
          "Power connected",
          format!("Charging is pending at {charge}%"),
        ),
        "charging" => (
          "-charging",
          "Charging started",
          format!("{charge}% charged"),
        ),
        _ => ("", "Power connected", format!("Battery is at {charge}%")),
      };
      notify(stop, charge, "battery-charging", icon, title, &body)
    }
    _ => Err(io::Error::other("Invalid battery command")),
  }
}
