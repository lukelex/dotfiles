//! Standalone compatibility commands and pactl fallback.
mod mixer;
mod pulse;
use mixer::{change, pactl_until, snapshot};
use pulse::{Change, Inventory, Pulse};
use serde_json::Value;
use std::{
  env,
  ffi::OsString,
  io,
  time::{Duration, Instant},
};
// Read both lists before the defaults, under the original single deadline.
// Only the two device arrays belong in the panel; never send stream metadata.
fn devices(pulse: Option<&mut Pulse>) -> io::Result<()> {
  if let Some(pulse) = pulse {
    println!("{}", mixer::devices(pulse.list(Inventory::Panel)?));
    return Ok(());
  }
  let deadline = Instant::now() + Duration::from_secs(4);
  #[derive(serde::Deserialize, serde::Serialize)]
  struct Devices {
    #[serde(rename(deserialize = "sinks", serialize = "outputs"))]
    outputs: Vec<Value>,
    #[serde(rename(deserialize = "sources", serialize = "inputs"))]
    inputs: Vec<Value>,
    #[serde(skip_deserializing)]
    defaults: Value,
  }
  let mut data: Devices = serde_json::from_slice(&pactl_until(&["-f", "json", "list"], deadline)?)?;
  data.defaults = serde_json::from_slice(&pactl_until(&["-f", "json", "info"], deadline)?)?;
  println!("{}", serde_json::to_string(&data)?);
  Ok(())
}
fn run(args: &[OsString], pulse: Option<&mut Pulse>) -> io::Result<()> {
  let data = match args {
    [] => snapshot(pulse)?,
    [req] => change(&serde_json::from_slice(req.as_encoded_bytes())?, pulse)?.0,
    _ => return Err(io::Error::other("Expected at most one mixer request")),
  };
  println!("{data}");
  Ok(())
}
fn main() -> io::Result<()> {
  let args: Vec<_> = env::args_os().skip(1).collect();
  match args.as_slice() {
    [op] if op == "subscribe" => {
      let mut pulse = Pulse::connect()?;
      pulse.subscribe(|devices| println!("{}", if devices { "devices" } else { "streams" }))?;
      println!("devices");
      loop {
        pulse.step(true)?;
      }
    }
    [op, kind, name] if op == "switch" => {
      if !Pulse::connect()?.switch(&kind.to_string_lossy(), &name.to_string_lossy())? {
        std::process::exit(2);
      }
      Ok(())
    }
    // Only fall back at connect time, never retry an unconfirmed write.
    [op] if op == "audio-devices" => devices(Pulse::connect().ok().as_mut()),
    [op, rest @ ..] if op == "audio-mixer" => run(rest, Pulse::connect().ok().as_mut()),
    _ => Err(io::Error::other(
      "Expected subscribe, audio-devices or audio-mixer [JSON]",
    )),
  }
}
