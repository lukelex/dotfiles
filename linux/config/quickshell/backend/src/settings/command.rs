use qs_backend::atomic;
pub(crate) use qs_backend::settings::{describe, file, home, load, local_file, profiles, update};
use serde_json::{json, Value};
use std::{ffi::OsString, io, os::unix::process::CommandExt, process::Command};

#[path = "apply.rs"]
mod apply;

pub(crate) fn apply_section(section: &str) -> io::Result<()> {
  apply::section(&load()?, section)
}

pub(crate) fn apply_x11_input() -> io::Result<()> {
  crate::x11::apply(&load()?["input"]).map_err(|e| io::Error::other(e.to_string()))
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let args = args
    .iter()
    .map(|s| {
      s.to_str()
        .ok_or_else(|| io::Error::other("Invalid settings argument"))
    })
    .collect::<io::Result<Vec<_>>>()?;
  let data = match args.as_slice() {
    ["profiles", action, url, keys] => {
      let result = profiles::run(action, url, keys)?;
      if !result.is_empty() {
        println!("{result}");
      }
      return Ok(());
    }
    ["set", key, raw] => update(json!({(*key):serde_json::from_str::<Value>(raw)?}), None)?,
    ["patch", raw] => update(serde_json::from_str(raw)?, None)?,
    ["patch", raw, expected] => update(
      serde_json::from_str(raw)?,
      Some(serde_json::from_str(expected)?),
    )?,
    ["describe"] => {
      println!("{}", describe()?);
      return Ok(());
    }
    ["validate"] => return load().map(drop),
    ["get"] => load()?,
    ["get", key] => {
      let data = load()?;
      let value = key
        .split('.')
        .try_fold(&data, |v, k| v.get(k))
        .ok_or_else(|| io::Error::other("Unknown preference"))?;
      println!("{value}");
      return Ok(());
    }
    ["run-idle"] => return Err(idle_command()?.exec()),
    ["run-night-light"] => {
      return Err(
        Command::new("gammastep")
          .arg("-c")
          .arg(apply::night(&load()?)?)
          .exec(),
      )
    }
    ["apply"] => return apply_section("all"),
    ["apply", section] => return apply_section(section),
    ["apply-x11-input"] => return apply_x11_input(),
    _ => return Err(io::Error::other("Invalid settings command")),
  };
  println!("{data}");
  Ok(())
}
pub fn idle_command() -> io::Result<Command> {
  apply::idle_command(&load()?)
}
