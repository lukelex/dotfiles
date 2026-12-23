//! Only an explicit check/apply may look up location. The subscribed safety
//! probe is strictly local; any uncertainty invalidates the suggestion.
use dbus::blocking::{stdintf::org_freedesktop_dbus::Properties, Connection};
use qs_backend::{
  query,
  timedated::{self, Change},
};
use serde_json::{json, Value};
use std::{
  env,
  ffi::OsString,
  fs,
  io::{self, Read},
  os::unix::net::UnixStream,
  path::Path,
  process::Command,
  time::{Duration, Instant},
};

fn command(args: &[&str], seconds: u64, stop: Option<&UnixStream>) -> Option<String> {
  let result = query::run(
    Command::new(args[0]).env("LC_ALL", "C").args(&args[1..]),
    seconds,
    stop,
  )
  .ok()?;
  result
    .status
    .success()
    .then(|| String::from_utf8(result.stdout).ok())
    .flatten()
}

fn tunnel(kind: &str) -> bool {
  matches!(
    kind.to_ascii_lowercase().as_str(),
    "vpn" | "wireguard" | "tun"
  )
}

fn network_manager(bus: &Connection) -> Option<bool> {
  const NM: &str = "org.freedesktop.NetworkManager";
  let end = Instant::now() + Duration::from_secs(2);
  let paths: Vec<dbus::Path<'static>> = bus
    .with_proxy(
      NM,
      "/org/freedesktop/NetworkManager",
      Duration::from_secs(2),
    )
    .get(NM, "ActiveConnections")
    .ok()?;
  for path in paths {
    let left = end.checked_duration_since(Instant::now())?;
    let kind: String = bus
      .with_proxy(NM, path, left)
      .get("org.freedesktop.NetworkManager.Connection.Active", "Type")
      .ok()?;
    if kind.is_empty() || tunnel(&kind) {
      return Some(false);
    }
  }
  Some(true)
}

fn interfaces(root: &Path) -> io::Result<bool> {
  for entry in fs::read_dir(root)? {
    let entry = entry?;
    let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
    if ["tun", "tap", "wg", "tailscale", "nordlynx", "ppp", "zt"]
      .iter()
      .any(|prefix| name.starts_with(prefix))
      || entry.path().join("tun_flags").try_exists()?
    {
      return Ok(false);
    }
  }
  Ok(true)
}

pub fn safe(bus: Option<&Connection>, stop: Option<&UnixStream>) -> bool {
  let clear = bus.and_then(network_manager).unwrap_or_else(|| {
    command(
      &[
        "nmcli",
        "-t",
        "-f",
        "TYPE",
        "connection",
        "show",
        "--active",
      ],
      5,
      stop,
    )
    .is_some_and(|text| !text.lines().any(tunnel))
  });
  if !clear || !interfaces(Path::new("/sys/class/net")).unwrap_or(false) {
    return false;
  }
  let Some(paths) = env::var_os("PATH") else {
    return false;
  };
  if !env::split_paths(&paths).any(|dir| dir.join("nordvpn").is_file()) {
    return true;
  }
  command(&["nordvpn", "status"], 8, stop).is_some_and(|text| {
    text.lines().any(|line| {
      line
        .strip_prefix("Status:")
        .is_some_and(|v| v.trim() == "Disconnected")
    })
  })
}

fn location(data: &str) -> Option<String> {
  if data.len() > 65536 {
    return None;
  }
  let body: Value = serde_json::from_str(data).ok()?;
  let zone = body["timezone"]["id"].as_str()?;
  if body["success"] != true
    || zone.split('/').any(str::is_empty)
    || !zone
      .bytes()
      .all(|b| b.is_ascii_alphanumeric() || b"_+-/".contains(&b))
  {
    return None;
  }
  let mut header = [0; 4];
  fs::File::open(Path::new("/usr/share/zoneinfo").join(zone))
    .ok()?
    .read_exact(&mut header)
    .ok()?;
  (header == *b"TZif").then(|| zone.to_owned())
}

fn suggest(args: &[&str], clear: impl Fn() -> bool, stop: Option<&UnixStream>) -> Option<Value> {
  if !clear() {
    return None;
  }
  let zone = location(&command(
    &[
      "curl",
      "-q",
      "--fail",
      "--silent",
      "--max-time",
      "8",
      "--max-filesize",
      "65536",
      "https://ipwho.is/",
    ],
    9,
    stop,
  )?)?;
  if !clear() {
    return None;
  }
  let current = || {
    timedated::current(stop, || {
      command(
        &["timedatectl", "show", "--property=Timezone", "--value"],
        8,
        stop,
      )
      .map(|s| s.trim().to_string())
      .filter(|s| !s.is_empty())
    })
  };
  let before = current()?;
  if args[0] == "check" {
    return Some(json!({"safe":true,"zone":zone,"current":before}));
  }
  if args[1] != zone.as_str() || args[2] != before.as_str() {
    return Some(
      json!({"safe":true,"error":"The suggested or current timezone changed. Check again."}),
    );
  }
  if !clear() {
    return None;
  }
  if timedated::set(Change::Zone(&zone), 45, stop, || {
    command(&["timedatectl", "set-timezone", &zone], 45, stop)
      .map(drop)
      .ok_or_else(|| io::Error::other("Timezone change failed"))
  })
  .is_ok()
    && current().as_ref() == Some(&zone)
  {
    Some(json!({"safe":true,"applied":zone}))
  } else {
    Some(json!({"safe":true,"error":"Could not change the system timezone. Check authorization."}))
  }
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let args = args
    .iter()
    .map(|s| {
      s.to_str()
        .ok_or_else(|| io::Error::other("Invalid timezone argument"))
    })
    .collect::<io::Result<Vec<_>>>()?;
  println!("{}", action(&args, None)?);
  Ok(())
}

pub fn action(args: &[&str], stop: Option<&UnixStream>) -> io::Result<String> {
  static APPLY: std::sync::Mutex<()> = std::sync::Mutex::new(());
  let clear =
    || qs_backend::system_read(|bus| safe(Some(bus), stop)).unwrap_or_else(|_| safe(None, stop));
  let result = match args {
    ["safe"] => Some(json!({"safe":clear()})),
    ["check"] => suggest(args, clear, stop),
    ["apply", _, _] => {
      let _guard = APPLY
        .try_lock()
        .map_err(|_| io::Error::other("Timezone change in progress"))?;
      suggest(args, clear, stop)
    }
    _ => return Err(io::Error::other("Invalid timezone request")),
  };
  Ok(result.unwrap_or_else(|| json!({"safe":false})).to_string())
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn reject_unknown_locations_and_tunnels() {
    for zone in [
      "../etc/passwd",
      "/etc/localtime",
      "Europe//Oslo",
      "zone1970.tab",
      "Europe/Unknown",
    ] {
      assert!(location(&json!({"success":true,"timezone":{"id":zone}}).to_string()).is_none());
    }
    assert!(location(&" ".repeat(65537)).is_none());
    let tmp = tempfile::tempdir().unwrap();
    let link = tmp.path().join("eth0");
    fs::create_dir(&link).unwrap();
    assert!(interfaces(tmp.path()).unwrap());
    fs::write(link.join("tun_flags"), "0").unwrap();
    assert!(!interfaces(tmp.path()).unwrap());
    fs::remove_file(link.join("tun_flags")).unwrap();
    fs::create_dir(tmp.path().join("wg0")).unwrap();
    assert!(!interfaces(tmp.path()).unwrap());
  }
}
