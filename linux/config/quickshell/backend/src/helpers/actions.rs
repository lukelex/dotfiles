use super::{home, query};
use dbus::blocking::Connection;
use std::{
  env,
  io::{self, Write},
  os::unix::process::CommandExt,
  path::Path,
  process::{self, Command},
  time::Duration,
};

fn invalid() -> io::Error {
  io::Error::other("Invalid desktop action")
}
fn executable(path: &Path) -> bool {
  path.is_file() && rustix::fs::access(path, rustix::fs::Access::EXEC_OK).is_ok()
}
pub(super) fn installed(name: &str) -> bool {
  env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|d| executable(&d.join(name)))
}

pub fn kmonad() -> io::Result<()> {
  let manager = home()?.join(".local/bin/kmonad-device-manager");
  let missing = i32::from(!installed("kmonad")) + 2 * i32::from(!executable(&manager));
  if missing != 0 {
    process::exit(80 + missing)
  }
  Err(Command::new(manager).args(["snapshot", "--json"]).exec())
}

pub fn music(op: &str) -> io::Result<()> {
  use dbus::blocking::BlockingSender;
  let method = match op {
    "toggle" => "PlayPause",
    "previous" => "Previous",
    "next" => "Next",
    "pause" => "Pause",
    "play" => "Play",
    _ => return Err(invalid()),
  };
  let mut msg = dbus::Message::new_method_call(
    "org.mpris.MediaPlayer2.playerctld",
    "/org/mpris/MediaPlayer2",
    "org.mpris.MediaPlayer2.Player",
    method,
  )
  .unwrap();
  msg.set_auto_start(false);
  let bus = Connection::new_session().map_err(io::Error::other)?;
  match bus.send_with_reply_and_block(msg, Duration::from_secs(2)) {
    Ok(_) => Ok(()),
    Err(e)
      if matches!(
        e.name(),
        Some(
          "org.freedesktop.DBus.Error.ServiceUnknown" | "org.freedesktop.DBus.Error.NameHasNoOwner"
        )
      ) =>
    {
      Err(
        Command::new("playerctl")
          .arg(if op == "toggle" { "play-pause" } else { op })
          .exec(),
      )
    }
    Err(e) => Err(io::Error::other(e)),
  }
}

pub fn vpn(args: &[&str]) -> io::Result<()> {
  let seconds = match args {
    ["installed"] => process::exit(i32::from(!installed("nordvpn"))),
    ["countries"] | ["status"] => 10,
    ["connect"] | ["disconnect"] => 45,
    ["connect", where_to]
      if where_to.starts_with(|c: char| c.is_ascii_alphabetic())
        && where_to
          .bytes()
          .all(|c| c.is_ascii_alphabetic() || b" _-".contains(&c)) =>
    {
      45
    }
    _ => return Err(invalid()),
  };
  let out = match query::run(
    Command::new("nordvpn").env("LC_ALL", "C").args(args),
    seconds,
    None,
  ) {
    Err(e) if e.kind() == io::ErrorKind::TimedOut => process::exit(124),
    other => other?,
  };
  io::stdout().write_all(&out.stdout)?;
  io::stderr().write_all(&out.stderr)?;
  process::exit(out.status.code().unwrap_or(1))
}

pub fn effects(on: bool) -> io::Result<()> {
  use dbus::blocking::BlockingSender;
  let bus = Connection::new_session().map_err(io::Error::other)?;
  let mut msg = dbus::Message::new_method_call(
    "in.co.funinkina.Daemon",
    "/in/co/funinkina/Daemon",
    "in.co.funinkina.Effects1",
    "SetBypass",
  )
  .unwrap()
  .append1(on);
  msg.set_auto_start(false);
  bus
    .send_with_reply_and_block(msg, Duration::from_secs(5))
    .map_err(io::Error::other)?;
  Ok(())
}

pub fn keep_awake(
  op: &str,
  seconds: &str,
  stop: Option<&std::os::unix::net::UnixStream>,
) -> io::Result<()> {
  let enabled = op == "on";
  if !matches!(op, "on" | "off") || seconds.parse::<u32>().is_err() {
    return Err(invalid());
  }
  let _ = super::checked_until_closed(
    Command::new("xautolock").arg(if enabled { "-disable" } else { "-enable" }),
    1,
    stop,
  );
  if enabled {
    super::checked_until_closed(Command::new("xset").args(["s", "off", "-dpms"]), 1, stop)?;
  } else {
    let _ = super::checked_until_closed(Command::new("xset").args(["s", "on", "+dpms"]), 1, stop);
    super::checked_until_closed(
      Command::new("xset").args(["dpms", seconds, "0", "0"]),
      1,
      stop,
    )?;
  }
  Ok(())
}

pub fn icon(name: &str) -> io::Result<()> {
  let path = crate::icons::lookup(name)?.ok_or_else(|| io::Error::other("Missing icon"))?;
  println!("{}", path.display());
  Ok(())
}

pub fn wifi(adapter: &str) -> io::Result<()> {
  println!("{}", serde_json::json!(crate::wifi::details(adapter)?));
  Ok(())
}
