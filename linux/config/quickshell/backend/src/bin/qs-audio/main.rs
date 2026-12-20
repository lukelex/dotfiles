//! Keep libpulse and its transitive dependencies out of always-on workers.
//! Each command owns one connection, including both sides of a verified edit.
mod mixer;

use libpulse_binding::{
  callbacks::ListResult,
  channelmap::{Map, Position},
  context::{
    subscribe::{Facility, InterestMaskSet as Mask},
    Context, FlagSet, State,
  },
  def::PortAvailable,
  mainloop::standard::Mainloop,
  proplist::Proplist,
  time::MicroSeconds,
  volume::{ChannelVolumes, Volume},
};
use serde_json::{json, Value};
use std::{
  cell::{Cell, RefCell},
  env, io,
  rc::Rc,
  time::{Duration, Instant},
};

#[derive(Clone, Copy)]
enum Inventory<'a> {
  Panel,
  Mixer,
  Playback(&'a str),
  Recording(&'a str),
}

enum Change<'a> {
  Volume(Vec<f64>),
  Mute(bool),
  Move(u32),
  Port(&'a str),
  Profile(&'a str),
}

fn properties(list: &Proplist) -> Value {
  let mut value = json!({});
  for key in [
    "application.name",
    "application.process.binary",
    "application.process.id",
    "device.serial",
    "node.name",
    "object.serial",
    "stream.monitor",
    "media.name",
    "device.description",
    "device.class",
    "media.class",
    "node.nick",
    "device.product.name",
    "device.profile.description",
    "device.icon_name",
    "device.bus",
  ] {
    if let Some(s) = list.get_str(key) {
      value[key] = Value::String(s);
    }
  }
  value
}

fn channels(map: &Map, volume: &ChannelVolumes) -> Value {
  let mut data = json!({});
  for (position, v) in map.get().iter().zip(volume.get()) {
    if let Some(name) = Position::to_string(*position) {
      data[name.as_ref()] = json!({"value":v.0});
    }
  }
  data
}

// libpulse has distinct source/sink structs with the same port fields.
macro_rules! device {
  ($d:ident) => {{
    let ports:Vec<_>=$d.ports.iter().map(|p|json!({"name":p.name,"description":p.description,
        "type":format!("{:?}",p.r#type),
        "availability":match p.available {PortAvailable::No=>"not available",PortAvailable::Yes=>"available",_=>"unknown"}
    })).collect();
    json!({"name":$d.name,"index":$d.index,"description":$d.description,
      "properties":properties(&$d.proplist),"mute":$d.mute,"volume":channels(&$d.channel_map,&$d.volume),
      "ports":ports,"active_port":$d.active_port.as_ref().and_then(|p|p.name.as_deref())})
  }};
}

struct Pulse {
  ctx: Context,
  events: Mainloop,
  end: Instant,
}
impl Pulse {
  fn connect() -> io::Result<Self> {
    let events = Mainloop::new().ok_or_else(|| io::Error::other("No PulseAudio main loop"))?;
    let mut ctx = Context::new(&events, "Quickshell audio")
      .ok_or_else(|| io::Error::other("No PulseAudio context"))?;
    ctx
      .connect(None, FlagSet::NOAUTOSPAWN, None)
      .map_err(io::Error::other)?;
    let mut pulse = Self {
      ctx,
      events,
      end: Instant::now() + Duration::from_secs(4),
    };
    while pulse.ctx.get_state() != State::Ready {
      pulse.step(false)?;
    }
    Ok(pulse)
  }
  fn step(&mut self, watch: bool) -> io::Result<()> {
    if matches!(self.ctx.get_state(), State::Failed | State::Terminated) {
      return Err(io::Error::other("PulseAudio disconnected"));
    }
    let timeout = if watch {
      None
    } else {
      let left = self
        .end
        .checked_duration_since(Instant::now())
        .ok_or_else(|| io::Error::new(io::ErrorKind::TimedOut, "PulseAudio timeout"))?;
      Some(MicroSeconds(left.as_micros() as u64))
    };
    self.events.prepare(timeout).map_err(io::Error::other)?;
    self.events.poll().map_err(io::Error::other)?;
    self.events.dispatch().map_err(io::Error::other)?;
    Ok(())
  }

  fn list(&mut self, inventory: Inventory<'_>) -> io::Result<Value> {
    let info = self.ctx.introspect();
    let data = Rc::new(RefCell::new(json!({})));
    let pending = Rc::new(Cell::new(0usize));
    let failed = Rc::new(Cell::new(false));
    // Pipeline lists, but publish only once every end-of-list was received.
    macro_rules! list {
      ($key:literal,$method:ident $(($name:expr))?,$v:ident,$item:expr) => {{
        let (data, pending, failed) = (data.clone(), pending.clone(), failed.clone());
        pending.set(pending.get() + 1);
        let mut rows = Vec::new();
        info.$method($($name,)? move |result| match result {
          ListResult::Item($v) => rows.push($item),
          ListResult::End => {
            data.borrow_mut()[$key] = Value::Array(std::mem::take(&mut rows));
            pending.set(pending.get() - 1);
          }
          ListResult::Error => failed.set(true),
        });
      }};
    }
    // Switching needs only one direction and the identities used to
    // detect index reuse. Keep the same two reads around the default change.
    match inventory {
      Inventory::Playback(name) => {
        list!(
          "sinks",
          get_sink_info_by_name(name),
          d,
          json!({
            "index":d.index,"name":d.name,"serial":d.proplist.get_str("object.serial")
          })
        );
        list!(
          "sink_inputs",
          get_sink_input_info_list,
          s,
          json!({
            "index":s.index,"sink":s.sink,"serial":s.proplist.get_str("object.serial")
          })
        );
      }
      Inventory::Recording(name) => {
        list!(
          "sources",
          get_source_info_by_name(name),
          d,
          json!({
            "index":d.index,"name":d.name,"serial":d.proplist.get_str("object.serial")
          })
        );
        list!(
          "source_outputs",
          get_source_output_info_list,
          s,
          json!({
            "index":s.index,"source":s.source,"serial":s.proplist.get_str("object.serial")
          })
        );
      }
      Inventory::Panel | Inventory::Mixer => {
        list!("sinks", get_sink_info_list, d, device!(d));
        list!("sources", get_source_info_list, d, {
          let mut row = device!(d);
          row["monitor_of_sink"] = json!(d.monitor_of_sink);
          row
        });
        if matches!(inventory, Inventory::Mixer) {
          list!(
            "sink_inputs",
            get_sink_input_info_list,
            s,
            json!({"index":s.index,"client":s.client.map(|id|id.to_string()),"sink":s.sink,
        "volume":channels(&s.channel_map,&s.volume),"mute":s.mute,"corked":s.corked,"properties":properties(&s.proplist)})
          );
          list!(
            "source_outputs",
            get_source_output_info_list,
            s,
            json!({"index":s.index,"client":s.client.map(|id|id.to_string()),"source":s.source,
        "volume":channels(&s.channel_map,&s.volume),"mute":s.mute,"corked":s.corked,"properties":properties(&s.proplist)})
          );
          list!("cards", get_card_info_list, c, {
            let profiles: Vec<_> = c
              .profiles
              .iter()
              .map(|p| json!({"name":p.name,"description":p.description,"available":p.available}))
              .collect();
            json!({"index":c.index,"name":c.name,"properties":properties(&c.proplist),"profiles":profiles,
          "active_profile":c.active_profile.as_ref().and_then(|p|p.name.as_deref())})
          });
        } else {
          let (data, pending) = (data.clone(), pending.clone());
          pending.set(pending.get() + 1);
          info.get_server_info(move |s|{
        data.borrow_mut()["defaults"]=json!({"default_sink_name":s.default_sink_name,"default_source_name":s.default_source_name});
        pending.set(pending.get()-1);
      });
        }
      }
    }
    while pending.get() > 0 {
      if failed.get() {
        return Err(io::Error::other("Incomplete mixer response"));
      }
      self.step(false)?;
    }
    Ok(data.take())
  }

  fn confirm(&mut self, start: impl FnOnce(&mut Context, Box<dyn FnMut(bool)>)) -> io::Result<()> {
    let done = Rc::new(Cell::new(None));
    let result = done.clone();
    start(&mut self.ctx, Box::new(move |ok| result.set(Some(ok))));
    while done.get().is_none() {
      self.step(false)?;
    }
    if done.get() == Some(true) {
      Ok(())
    } else {
      Err(io::Error::other("PulseAudio rejected the request"))
    }
  }

  fn set(&mut self, target: &str, id: u32, change: Change) -> io::Result<()> {
    let mut info = self.ctx.introspect();
    let mut volume = ChannelVolumes::default();
    if let Change::Volume(levels) = &change {
      if levels.is_empty() || levels.len() > 32 {
        return Err(io::Error::other("Invalid channel count"));
      }
      volume.set_len(levels.len() as u8);
      for (v, level) in volume.get_mut().iter_mut().zip(levels) {
        *v = Volume((level * 65536. / 100.).round() as u32);
      }
    }
    self.confirm(|_, callback| {
      let cb = Some(callback);
      match (target, change) {
        ("sink", Change::Volume(_)) => info.set_sink_volume_by_index(id, &volume, cb),
        ("source", Change::Volume(_)) => info.set_source_volume_by_index(id, &volume, cb),
        ("sink-input", Change::Volume(_)) => info.set_sink_input_volume(id, &volume, cb),
        ("source-output", Change::Volume(_)) => info.set_source_output_volume(id, &volume, cb),
        ("sink", Change::Mute(on)) => info.set_sink_mute_by_index(id, on, cb),
        ("source", Change::Mute(on)) => info.set_source_mute_by_index(id, on, cb),
        ("sink-input", Change::Mute(on)) => info.set_sink_input_mute(id, on, cb),
        ("source-output", Change::Mute(on)) => info.set_source_output_mute(id, on, cb),
        ("sink-input", Change::Move(to)) => info.move_sink_input_by_index(id, to, cb),
        ("source-output", Change::Move(to)) => info.move_source_output_by_index(id, to, cb),
        ("sink", Change::Port(port)) => info.set_sink_port_by_index(id, port, cb),
        ("source", Change::Port(port)) => info.set_source_port_by_index(id, port, cb),
        ("card", Change::Profile(name)) => info.set_card_profile_by_index(id, name, cb),
        _ => unreachable!("validated mixer operation"),
      };
    })
  }
  fn switch(&mut self, kind: &str, name: &str) -> io::Result<()> {
    if name.is_empty() {
      return Err(io::Error::other("Missing audio device name"));
    }
    let (inventory, devices, streams, target) = match kind {
      "sink" => (
        Inventory::Playback(name),
        "sinks",
        "sink_inputs",
        "sink-input",
      ),
      "source" => (
        Inventory::Recording(name),
        "sources",
        "source_outputs",
        "source-output",
      ),
      _ => return Err(io::Error::other("Unknown audio device kind")),
    };
    let before = self.list(inventory)?;
    let device = before[devices]
      .as_array()
      .unwrap()
      .iter()
      .find(|d| d["name"] == name)
      .ok_or_else(|| io::Error::other("Audio device no longer available"))?;
    let index = device["index"].as_u64().unwrap() as u32;
    self.confirm(|ctx, done| {
      if kind == "sink" {
        ctx.set_default_sink(name, done);
      } else {
        ctx.set_default_source(name, done);
      }
    })?;
    // Never migrate a new stream that reused a captured index. A stream
    // that ended between enumeration and the move needs no migration.
    let current = self.list(inventory)?;
    let matches = |a: &Value, b: &Value| a["index"] == b["index"] && a["serial"] == b["serial"];
    if !current[devices]
      .as_array()
      .unwrap()
      .iter()
      .any(|d| d["name"] == name && matches(d, device))
    {
      return Err(io::Error::other("Audio device replaced during switch"));
    }
    let mut failures = Vec::new();
    for stream in current[streams].as_array().unwrap() {
      if stream[kind] == index
        || !before[streams]
          .as_array()
          .unwrap()
          .iter()
          .any(|s| matches(stream, s))
      {
        continue;
      }
      let id = stream["index"].as_u64().unwrap() as u32;
      if self.set(target, id, Change::Move(index)).is_err() {
        failures.push(stream);
      }
    }
    if !failures.is_empty() {
      // A failed move may itself mean the destination vanished. Recheck
      // stream identities independently of a lookup by destination name.
      let after = self.list(Inventory::Mixer)?;
      if after[streams]
        .as_array()
        .unwrap()
        .iter()
        .any(|s| failures.iter().any(|failed| matches(s, failed)))
      {
        std::process::exit(2);
      }
    }
    Ok(())
  }
  fn watch(&mut self) -> io::Result<()> {
    self
      .ctx
      .set_subscribe_callback(Some(Box::new(|facility, _, _| match facility {
        Some(Facility::SinkInput | Facility::SourceOutput) => println!("streams"),
        Some(Facility::Sink | Facility::Source | Facility::Card | Facility::Server) => {
          println!("devices")
        }
        _ => {}
      })));
    self.confirm(|ctx, done| {
      ctx.subscribe(
        Mask::SINK
          | Mask::SOURCE
          | Mask::CARD
          | Mask::SERVER
          | Mask::SINK_INPUT
          | Mask::SOURCE_OUTPUT,
        done,
      );
    })?;
    // Re-read once subscribed to close the initial read/subscribe race.
    println!("devices");
    loop {
      self.step(true)?;
    }
  }
}

fn main() -> io::Result<()> {
  let args: Vec<_> = env::args_os().skip(1).collect();
  match args.as_slice() {
    [op] if op == "subscribe" => Pulse::connect()?.watch(),
    [op, kind, name] if op == "switch" => {
      Pulse::connect()?.switch(&kind.to_string_lossy(), &name.to_string_lossy())
    }
    // Only fall back at connect time, never retry an unconfirmed write.
    [op] if op == "audio-devices" => mixer::devices(Pulse::connect().ok().as_mut()),
    [op, rest @ ..] if op == "audio-mixer" => mixer::run(rest, Pulse::connect().ok().as_mut()),
    _ => Err(io::Error::other(
      "Expected subscribe, audio-devices or audio-mixer [JSON]",
    )),
  }
}
