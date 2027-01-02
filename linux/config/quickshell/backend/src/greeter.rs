//! Unprivileged greeter requests. No session bus, home directory or credentials.
use dbus::blocking::Connection;
use std::{fs, io, path::Path, time::Duration};
#[path = "greeter_frame.rs"]
mod frame;

const LOGIN: &str = "org.freedesktop.login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const TIMEOUT: Duration = Duration::from_millis(900);
const ACTIONS: [&str; 3] = ["Suspend", "Reboot", "PowerOff"];

fn invalid() -> io::Error {
  io::Error::other("Unavailable greeter action")
}

fn panel(root: &Path, steps: i32) -> io::Result<(String, u32, u32)> {
  let mut entries = fs::read_dir(root)?;
  let dir = entries.next().ok_or_else(invalid)??;
  if entries.next().is_some() || !(-20..=20).contains(&steps) {
    return Err(invalid());
  }
  let read = |name| -> io::Result<u32> {
    fs::read_to_string(dir.path().join(name))?
      .trim()
      .parse()
      .map_err(|_| invalid())
  };
  let max = read("max_brightness")?;
  let current = read("brightness")?;
  if max == 0 || current > max {
    return Err(invalid());
  }
  let step = i64::from(max).div_euclid(20).max(1);
  let target = (i64::from(current) + step * i64::from(steps)).clamp(step, i64::from(max));
  Ok((
    dir.file_name().into_string().map_err(|_| invalid())?,
    target as u32,
    max,
  ))
}

// Called by startx as the authenticated user, before the profile starts
// wallpaper selection. No image decoding or session services on this path.
fn paint_root() -> Result<(), Box<dyn std::error::Error>> {
  use x11rb::{
    connection::Connection,
    protocol::xproto::{ChangeWindowAttributesAux, ConnectionExt},
  };
  let (conn, index) = x11rb::connect(None)?;
  let screen = &conn.setup().roots[index];
  let pixel = conn
    .alloc_color(screen.default_colormap, 0x1111, 0x1818, 0x2020)?
    .reply()?
    .pixel;
  conn
    .change_window_attributes(
      screen.root,
      &ChangeWindowAttributesAux::new().background_pixel(pixel),
    )?
    .check()?;
  conn.clear_area(false, screen.root, 0, 0, 0, 0)?.check()?;
  Ok(())
}

fn accounts(passwd: &str, limits: &str) -> String {
  let bound = |key: &str, fallback: u32| {
    limits
      .lines()
      .find_map(|line| {
        let mut fields = line.split_whitespace();
        if fields.next()? != key {
          return None;
        }
        fields.next()?.parse().ok()
      })
      .unwrap_or(fallback)
  };
  let regular = bound("UID_MIN", 1000)..=bound("UID_MAX", 60000);
  let mut names = Vec::new();
  for line in passwd.lines() {
    let fields = line.split(':').collect::<Vec<_>>();
    let [name, _, uid, _, _, _, shell] = fields.as_slice() else {
      continue;
    };
    let Ok(uid) = uid.parse::<u32>() else {
      continue;
    };
    if regular.contains(&uid)
      && !matches!(uid, 0 | 65534)
      && !matches!(shell.rsplit('/').next(), Some("false" | "nologin"))
      && !name.is_empty()
      && !name.chars().any(char::is_control)
    {
      names.push(*name);
    }
  }
  names.sort_unstable();
  names.dedup();
  names.join("\n")
}

#[test]
fn lists_only_regular_local_login_accounts() {
  let passwd = "root:x:0:0::/:/bin/sh\nsvc:x:999:1::/:/bin/sh\nzoe:x:1001:1::/:/bin/sh\n\
    hidden:x:1002:1::/:/usr/bin/nologin\namy:x:1000:1::/:/bin/bash\nbot:x:1003:1::/:/bin/false";
  assert_eq!(accounts(passwd, ""), "amy\nzoe");
  assert_eq!(accounts(passwd, "UID_MIN 1001\nUID_MAX 1001"), "zoe");
}

pub fn run(args: &[String]) -> io::Result<String> {
  match args {
    [cmd] if cmd == "accounts" => {
      return Ok(accounts(
        &fs::read_to_string("/etc/passwd")?,
        &fs::read_to_string("/etc/login.defs").unwrap_or_default(),
      ));
    }
    [cmd] if cmd == "paint-root" => {
      return paint_root()
        .map(|_| String::new())
        .map_err(|e| io::Error::other(e.to_string()))
    }
    [cmd, stamp, scene] if cmd == "daylight" => {
      let time = stamp.parse::<i64>().map_err(|_| invalid())?;
      return frame::prepare(time, scene);
    }
    _ => (),
  }
  let bus = Connection::new_system().map_err(io::Error::other)?;
  let manager = bus.with_proxy(LOGIN, "/org/freedesktop/login1", TIMEOUT);
  let allowed = |action: &str| {
    let reply: Result<(String,), _> =
      manager.method_call(MANAGER, format!("Can{action}").as_str(), ());
    matches!(reply, Ok((result,)) if result == "yes")
  };
  match args {
    [cmd] if cmd == "sessions" => {
      type Session = (String, u32, String, String, dbus::Path<'static>);
      let (sessions,): (Vec<Session>,) = manager
        .method_call(MANAGER, "ListSessions", ())
        .map_err(io::Error::other)?;
      // Include locked, remote and switched-away sessions. Only publish a flag.
      let greeter = rustix::process::getuid().as_raw();
      Ok(
        if sessions.iter().any(|s| s.1 != greeter) {
          "occupied"
        } else {
          "clear"
        }
        .into(),
      )
    }
    [cmd] if cmd == "actions" => Ok(
      ACTIONS
        .into_iter()
        .filter(|a| allowed(a))
        .collect::<Vec<_>>()
        .join(" "),
    ),
    [action] if ACTIONS.contains(&action.as_str()) && allowed(action) => {
      manager
        .method_call::<(), _, _, _>(MANAGER, action.as_str(), (false,))
        .map_err(io::Error::other)?;
      Ok("ok".into())
    }
    [cmd, amount] if cmd == "brightness" => {
      let steps = amount.parse().map_err(|_| invalid())?;
      let (name, value, max) = panel(Path::new("/sys/class/backlight"), steps)?;
      let session = bus.with_proxy(LOGIN, "/org/freedesktop/login1/session/self", TIMEOUT);
      session
        .method_call::<(), _, _, _>(
          "org.freedesktop.login1.Session",
          "SetBrightness",
          ("backlight", name, value),
        )
        .map_err(io::Error::other)?;
      Ok(((u64::from(value) * 100 + u64::from(max) / 2) / u64::from(max)).to_string())
    }
    _ => Err(invalid()),
  }
}

#[test]
fn brightness_stays_visible_and_refuses_ambiguous_devices() {
  let dir = tempfile::tempdir().unwrap();
  let device = dir.path().join("internal");
  fs::create_dir(&device).unwrap();
  fs::write(device.join("max_brightness"), "200\n").unwrap();
  fs::write(device.join("brightness"), "110\n").unwrap();
  assert_eq!(panel(dir.path(), -1).unwrap().1, 100);
  assert_eq!(panel(dir.path(), -20).unwrap().1, 10);
  assert_eq!(panel(dir.path(), 20).unwrap().1, 200);
  assert!(panel(dir.path(), 21).is_err());
  fs::create_dir(dir.path().join("other")).unwrap();
  assert!(panel(dir.path(), 1).is_err());
}
