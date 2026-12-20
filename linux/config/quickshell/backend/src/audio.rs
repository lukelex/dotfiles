//! A single Pulse context handles subscription, inventory and verified edits.
#[path = "bin/qs-audio/mixer.rs"]
mod mixer;
#[path = "bin/qs-audio/pulse.rs"]
mod pulse;

use crate::server::Output;
use libpulse_binding::mainloop::{api::Mainloop, events::io::FlagSet};
use pulse::{Change, Inventory, Pulse};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
  cell::Cell,
  io::{self, BufRead, BufReader},
  os::{fd::AsRawFd, unix::net::UnixStream},
  rc::Rc,
  time::{Duration, Instant},
};

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
enum Request {
  Refresh { mixer: bool },
  Switch { kind: String, name: String },
  Change { edit: Value },
}

fn snapshot(raw: Value, detailed: bool) -> io::Result<Value> {
  let mut frame = json!({});
  if detailed {
    frame["mixer"] = mixer::normalize(&raw)?;
  }
  frame["devices"] = mixer::devices(raw);
  Ok(frame)
}

fn read(pulse: &mut Pulse, detailed: bool) -> io::Result<Value> {
  let inventory = if detailed {
    Inventory::Mixer
  } else {
    Inventory::Panel
  };
  snapshot(pulse.list(inventory)?, detailed)
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  let mut pulse = Pulse::connect()?;
  let detailed = Rc::new(Cell::new(false));
  let dirty = Rc::new(Cell::new(false));
  let mode = detailed.clone();
  let pending = dirty.clone();
  pulse.subscribe(move |devices| {
    if devices || mode.get() {
      pending.set(true);
    }
  })?;

  // Wake the Pulse loop on commands and EOF, including while audio is idle.
  let ready = Rc::new(Cell::new(false));
  let wake = ready.clone();
  let mut control = pulse
    .events
    .new_io_event(
      input.as_raw_fd(),
      FlagSet::INPUT,
      Box::new(move |mut event, _, _| {
        event.enable(FlagSet::NULL);
        wake.set(true);
      }),
    )
    .ok_or_else(|| io::Error::other("Cannot watch audio requests"))?;
  let mut reader = BufReader::new(input);
  let mut refresh = None;
  loop {
    if ready.replace(false) || !reader.buffer().is_empty() {
      let mut line = String::new();
      reader.read_line(&mut line)?;
      if !line.ends_with('\n') {
        return Ok(());
      }
      control.enable(FlagSet::INPUT);
      let request: Request = serde_json::from_str(&line)?;
      pulse.end = Instant::now() + Duration::from_secs(4);
      dirty.set(false);
      refresh = None;
      match request {
        Request::Refresh { mixer } => {
          detailed.set(mixer);
          out.data(read(&mut pulse, mixer)?)?;
        }
        Request::Switch { kind, name } => {
          let code = match pulse.switch(&kind, &name) {
            Ok(true) => 0,
            Ok(false) => 2,
            Err(_) => 1,
          };
          let mut frame = read(&mut pulse, detailed.get())?;
          frame["switch"] = json!(code);
          out.data(frame)?;
        }
        Request::Change { edit } => match mixer::change(&edit, Some(&mut pulse)) {
          Ok((mixer, devices)) => {
            out.data(json!({"changed":true,"mixer":mixer,"devices":devices}))?
          }
          Err(error) => out.data(json!({"changed":false,"error":error.to_string()}))?,
        },
      }
      continue;
    }
    if dirty.replace(false) && refresh.is_none() {
      refresh = Some(Instant::now() + Duration::from_millis(100));
    }
    if let Some(deadline) = refresh {
      pulse.end = deadline;
      match pulse.step(false) {
        Err(e) if e.kind() == io::ErrorKind::TimedOut => {
          refresh = None;
          pulse.end = Instant::now() + Duration::from_secs(4);
          out.data(read(&mut pulse, detailed.get())?)?;
        }
        result => result?,
      }
    } else {
      pulse.step(true)?;
    }
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn panel_and_mixer_share_inventory_without_leaking_streams_to_panel() {
    let raw = json!({"sinks":[{"index":3,"name":"speaker"}],"sources":[],
      "defaults":{"default_sink_name":"speaker"},"cards":[],"source_outputs":[],
      "sink_inputs":[{"index":4,"sink":3,"properties":{"application.name":"Music"}}]});
    let panel = snapshot(raw.clone(), false).unwrap();
    let both = snapshot(raw, true).unwrap();
    assert_eq!(panel["devices"], both["devices"]);
    assert!(!panel.to_string().contains("Music"));
    assert_eq!(both["mixer"]["streams"][0]["app"], "Music");
    assert_eq!(
      both["mixer"]["devices"][0]["name"],
      panel["devices"]["outputs"][0]["name"]
    );
  }
}
