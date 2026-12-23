type ResultX<T> = Result<T, Box<dyn std::error::Error>>;
use std::{ffi::OsString, io, os::unix::process::CommandExt, process::Command};
use x11rb::{
  connection::RequestConnection,
  protocol::{
    dpms::{self, ConnectionExt as _},
    xproto::{Blanking, ConnectionExt as _, Exposures},
  },
  rust_connection::RustConnection,
};

#[derive(Debug, PartialEq)]
enum Action {
  SaverOff,
  Inhibit,
  Restore,
  Standby(u16),
}

fn parse(args: &[&str]) -> io::Result<Action> {
  match args {
    ["s", "off"] => Ok(Action::SaverOff),
    ["s", "off", "-dpms"] => Ok(Action::Inhibit),
    ["s", "on", "+dpms"] => Ok(Action::Restore),
    ["dpms", seconds, "0", "0"] => seconds
      .parse()
      .map(Action::Standby)
      .map_err(io::Error::other),
    _ => Err(io::Error::other("Invalid screen action")),
  }
}

type Saver = (i16, i16, Blanking, Exposures);

fn prepare(action: &Action) -> ResultX<(RustConnection, Option<Saver>, bool)> {
  let (conn, _) = x11rb::connect(None)?;
  let saver = match action {
    Action::SaverOff | Action::Inhibit => {
      let old = conn.get_screen_saver()?.reply()?;
      Some((
        0,
        old.interval.try_into()?,
        old.prefer_blanking,
        old.allow_exposures,
      ))
    }
    Action::Restore => Some((-1, -1, Blanking::DEFAULT, Exposures::DEFAULT)),
    Action::Standby(_) => None,
  };
  // Like xset, tolerate servers without DPMS so the locker can still start.
  let dpms = *action != Action::SaverOff
    && conn
      .extension_information(dpms::X11_EXTENSION_NAME)?
      .is_some();
  Ok((conn, saver, dpms))
}

pub fn worker(args: &[OsString]) -> io::Result<()> {
  let words: Vec<_> = args
    .iter()
    .map(|s| s.to_str().unwrap_or_default())
    .collect();
  let action = parse(&words)?;
  let Ok((conn, saver, dpms)) = prepare(&action) else {
    return Err(Command::new("xset").args(args).exec());
  };
  // Even a failed send can have reached X. Never replay after this point.
  dispatch(&conn, action, saver, dpms).map_err(|e| io::Error::other(e.to_string()))
}

fn dispatch(
  conn: &RustConnection,
  action: Action,
  saver: Option<Saver>,
  dpms: bool,
) -> ResultX<()> {
  if let Some((timeout, interval, blanking, exposures)) = saver {
    conn
      .set_screen_saver(timeout, interval, blanking, exposures)?
      .check()?;
  }
  if dpms {
    match action {
      Action::Inhibit => conn.dpms_disable()?.check()?,
      Action::Restore => conn.dpms_enable()?.check()?,
      Action::Standby(seconds) => {
        conn.dpms_enable()?.check()?;
        conn.dpms_set_timeouts(seconds, 0, 0)?.check()?;
      }
      Action::SaverOff => {}
    }
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn screen_actions() {
    assert_eq!(parse(&["s", "off"]).unwrap(), Action::SaverOff);
    assert_eq!(parse(&["s", "off", "-dpms"]).unwrap(), Action::Inhibit);
    assert_eq!(parse(&["s", "on", "+dpms"]).unwrap(), Action::Restore);
    for seconds in [0, 1200, 65535] {
      assert_eq!(
        parse(&["dpms", &seconds.to_string(), "0", "0"]).unwrap(),
        Action::Standby(seconds)
      );
    }
    assert!(parse(&["dpms", "65536", "0", "0"]).is_err());
    assert!(parse(&["dpms", "1", "2", "3"]).is_err());
  }
}
