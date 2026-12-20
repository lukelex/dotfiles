//! Pulse-compatible mixer. Preserve JSON channel order: pactl volume args are positional.
use super::{Change, Inventory, Pulse};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
  ffi::OsString,
  io,
  process::Command,
  time::{Duration, Instant},
};

const KINDS: [(&str, &str); 5] = [
  ("output", "sink"),
  ("input", "source"),
  ("playback", "sink-input"),
  ("recording", "source-output"),
  ("card", "card"),
];
fn pactl(args: &[&str]) -> io::Result<Vec<u8>> {
  pactl_until(args, Instant::now() + Duration::from_secs(4))
}
fn pactl_until(args: &[&str], deadline: Instant) -> io::Result<Vec<u8>> {
  let result = qs_backend::query::run_until(Command::new("pactl").args(args), deadline, None)?;
  if !result.status.success() {
    return Err(io::Error::other(format!(
      "pactl failed: {}",
      String::from_utf8_lossy(&result.stderr).trim()
    )));
  }
  Ok(result.stdout)
}

// Read both lists before the defaults, under the original single deadline.
// Only the two device arrays belong in the panel; never send stream metadata.
pub fn devices(pulse: Option<&mut Pulse>) -> io::Result<()> {
  if let Some(pulse) = pulse {
    let mut raw = pulse.list(Inventory::Panel)?;
    println!(
      "{}",
      json!({"outputs":raw["sinks"].take(),"inputs":raw["sources"].take(),"defaults":raw["defaults"].take()})
    );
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
fn text(v: &Value) -> &str {
  v.as_str().unwrap_or_default()
}
fn string(v: &Value) -> String {
  if v.is_null() {
    String::new()
  } else {
    v.as_str()
      .map(str::to_owned)
      .unwrap_or_else(|| v.to_string())
  }
}
fn items(v: &Value) -> &[Value] {
  v.as_array().map(Vec::as_slice).unwrap_or_default()
}

// Match json.dumps(..., sort_keys=True) for the scalar fields used by audio-mixer.py.
fn scalar(v: &Value) -> String {
  let mut out = String::new();
  for c in v.to_string().chars() {
    if c < '\x7f' {
      out.push(c)
    } else {
      for code in c.encode_utf16(&mut [0; 2]) {
        out.push_str(&format!("\\u{code:04x}"))
      }
    }
  }
  out
}
fn token(kind: &str, item: &Value) -> String {
  let props = [
    "application.name",
    "application.process.binary",
    "application.process.id",
    "device.serial",
    "node.name",
    "object.serial",
  ]
  .map(|key| format!("\"{key}\": {}", scalar(&item["properties"][key])))
  .join(", ");
  let identity = format!(
    "[\"{kind}\", {}, {}, {}, {{{props}}}]",
    scalar(&item["index"]),
    scalar(&item["name"]),
    scalar(&item["client"])
  );
  format!("{:x}", Sha256::digest(identity.as_bytes()))
}
fn choices(item: &Value, card: bool) -> Vec<Value> {
  let source = if card {
    &item["profiles"]
  } else {
    &item["ports"]
  };
  let mut result = Vec::new();
  let mut append = |name: &Value, p: &Value| {
    if !name.is_string()
      || (card && (p["available"] == "no" || p["available"] == false))
      || (!card && matches!(text(&p["availability"]), "not available" | "no"))
    {
      return;
    }
    result.push(json!({"name":name,"description":p.get("description").unwrap_or(name)}));
  };
  if let Some(map) = source.as_object() {
    for (name, p) in map {
      append(&json!(name), p)
    }
  } else {
    for p in items(source) {
      append(&p["name"], p)
    }
  }
  result
}
fn entry(kind: &str, item: &Value) -> io::Result<Value> {
  if !item["index"].is_u64() {
    return Err(io::Error::other("Invalid mixer index"));
  }
  let mut channels = Vec::new();
  let mut peak = 0f64;
  if let Some(volume) = item["volume"].as_object() {
    for (name, level) in volume {
      let value = (level["value"]
        .as_f64()
        .ok_or_else(|| io::Error::other("Invalid channel volume"))?
        * 10000.
        / 65536.)
        .round_ties_even()
        / 100.;
      peak = peak.max(value);
      channels.push(json!({"name":name,"value":value}));
    }
  }
  let name = text(&item["name"]);
  let props = &item["properties"];
  let mut row = json!({"kind":kind,"index":item["index"],"token":token(kind,item),"name":name,
                     "channels":channels,"volume":peak,"muted":item["mute"]==true});
  match kind {
    "input" | "output" => {
      let sink = &item["monitor_of_sink"];
      let monitor = kind == "input"
        && (name.ends_with(".monitor") || (!sink.is_null() && sink != "" && sink != u32::MAX));
      let port = &item["active_port"];
      let description = item["description"].as_str().unwrap_or(name);
      row["description"] = json!(if monitor {
        format!("System audio — {description}")
      } else {
        description.to_owned()
      });
      row["monitor"] = json!(monitor);
      row["activePort"] = item.get("active_port").cloned().unwrap_or(json!(""));
      row["ports"] = json!(choices(item, false));
      row["labelData"] = Value::Null;
      if !monitor {
        let mut label = json!({"name":name,"description":item["description"],"active_port":port,"properties":{"node.nick":props["node.nick"]}});
        if let Some(p) = items(&item["ports"]).iter().find(|p| p["name"] == *port) {
          label["ports"] = json!([{"name":port,"description":p["description"],"type":p["type"],
            "properties":{"device.product.name":p["properties"]["device.product.name"]}}]);
        }
        row["labelData"] = label;
      }
    }
    "card" => {
      row["description"] = json!(props["device.description"].as_str().unwrap_or(name));
      let active = &item["active_profile"];
      row["activeProfile"] = json!(text(active.get("name").unwrap_or(active)));
      row["profiles"] = json!(choices(item, true));
    }
    _ => {
      let app = ["application.name", "application.process.binary"]
        .iter()
        .map(|k| text(&props[*k]))
        .find(|s| !s.is_empty())
        .unwrap_or("Unknown application");
      let mut pid = string(&props["application.process.id"]);
      if pid.is_empty() {
        pid = string(&item["client"])
      }
      row["app"] = json!(app);
      row["appKey"] = json!(format!("{}:{pid}", app.to_lowercase()));
      row["description"] = json!(props["media.name"]
        .as_str()
        .filter(|s| !s.is_empty())
        .unwrap_or(app));
      row["deviceIndex"] = item[if kind == "playback" { "sink" } else { "source" }].clone();
      row["paused"] = json!(item["corked"] == true);
    }
  }
  Ok(row)
}
fn snapshot(pulse: Option<&mut Pulse>) -> io::Result<Value> {
  let raw: Value = match pulse {
    Some(pulse) => pulse.list(Inventory::Mixer)?,
    None => serde_json::from_slice(&pactl(&["-f", "json", "list"])?)?,
  };
  let mut result = json!({"devices":[],"streams":[],"cards":[]});
  for (kind, singular) in KINDS {
    let key = format!("{}s", singular.replace('-', "_"));
    let rows = raw[&key]
      .as_array()
      .ok_or_else(|| io::Error::other("Incomplete mixer response"))?;
    let group = match kind {
      "card" => "cards",
      "input" | "output" => "devices",
      _ => "streams",
    };
    for item in rows {
      let props = &item["properties"];
      if group == "streams"
        && (props["application.name"] == "Quickshell Peak Detect"
          || matches!(
            string(&props["stream.monitor"]).to_lowercase().as_str(),
            "1" | "true"
          ))
      {
        continue;
      }
      result[group]
        .as_array_mut()
        .unwrap()
        .push(entry(kind, item)?);
    }
  }
  Ok(result)
}
fn resolve<'a>(state: &'a Value, kind: &str, token: &Value) -> Option<&'a Value> {
  ["devices", "streams", "cards"]
    .iter()
    .flat_map(|k| items(&state[*k]))
    .find(|v| v["kind"] == kind && v["token"] == *token)
}
fn change(req: &Value, mut pulse: Option<&mut Pulse>) -> io::Result<Value> {
  let kind = text(&req["kind"]);
  let singular = KINDS
    .iter()
    .find(|(k, _)| *k == kind)
    .ok_or_else(|| io::Error::other("Unsupported mixer target"))?
    .1;
  let state = snapshot(pulse.as_deref_mut())?;
  let target = resolve(&state, kind, &req["token"])
    .ok_or_else(|| io::Error::other("That audio target is no longer available"))?;
  let operation = text(&req["operation"]);
  let value = &req["value"];
  let index = u32::try_from(target["index"].as_u64().unwrap()).map_err(io::Error::other)?;
  let dest = if kind == "playback" {
    "output"
  } else {
    "input"
  };
  let channel = |c: &&Value| c["name"] == req["channel"];
  let update = match operation {
    "volume" | "channel" if kind != "card" => {
      let amount = value
        .as_f64()
        .filter(|v| (0.0..=150.0).contains(v))
        .ok_or_else(|| io::Error::other("Volume must be between 0 and 150%"))?;
      let channels = items(&target["channels"]);
      if operation == "channel" && !channels.iter().any(|c| channel(&c)) {
        return Err(io::Error::other(
          "That audio channel is no longer available",
        ));
      }
      let mut levels = Vec::new();
      let peak = target["volume"].as_f64().unwrap();
      for c in channels {
        let old = c["value"].as_f64().unwrap();
        let level = if operation == "channel" {
          if channel(&c) {
            amount
          } else {
            old
          }
        } else if peak > 0. {
          amount * old / peak
        } else {
          amount
        };
        levels.push(level);
      }
      if channels.is_empty() {
        levels.push(amount)
      }
      Change::Volume(levels)
    }
    "mute" if kind != "card" && value.is_boolean() => Change::Mute(value == true),
    "route" if matches!(kind, "playback" | "recording") => {
      let device = resolve(&state, dest, &req["deviceToken"])
        .ok_or_else(|| io::Error::other("That audio device is no longer available"))?;
      Change::Move(u32::try_from(device["index"].as_u64().unwrap()).map_err(io::Error::other)?)
    }
    "port" if matches!(kind, "output" | "input") => {
      if !items(&target["ports"]).iter().any(|p| p["name"] == *value) {
        return Err(io::Error::other("That device connector is unavailable"));
      }
      Change::Port(text(value))
    }
    "profile" if kind == "card" => {
      if !items(&target["profiles"])
        .iter()
        .any(|p| p["name"] == *value)
      {
        return Err(io::Error::other("That device mode is unavailable"));
      }
      Change::Profile(text(value))
    }
    _ => return Err(io::Error::other("Unsupported mixer operation")),
  };
  if let Some(connection) = pulse.as_deref_mut() {
    connection.set(singular, index, update)?;
  } else {
    let mut args = vec![format!("set-{singular}-{operation}"), index.to_string()];
    match update {
      Change::Volume(levels) => {
        args[0] = format!("set-{singular}-volume");
        args.extend(levels.into_iter().map(|v| format!("{v}%")));
      }
      Change::Move(dest) => {
        args[0] = format!("move-{singular}");
        args.push(dest.to_string());
      }
      Change::Mute(mute) => args.push(u8::from(mute).to_string()),
      Change::Port(name) | Change::Profile(name) => args.push(name.to_string()),
    }
    pactl(&args.iter().map(String::as_str).collect::<Vec<_>>())?;
  }
  let after = snapshot(pulse)?;
  let row = resolve(&after, kind, &req["token"]).ok_or_else(|| {
    io::Error::other("Audio target disappeared before the change could be confirmed")
  })?;
  let near = |v: &Value| (v.as_f64().unwrap() - value.as_f64().unwrap()).abs() < 1.;
  let ok = match operation {
    "volume" => near(&row["volume"]),
    "channel" => items(&row["channels"])
      .iter()
      .find(channel)
      .is_some_and(|c| near(&c["value"])),
    "mute" => row["muted"] == *value,
    "port" => row["activePort"] == *value,
    "profile" => row["activeProfile"] == *value,
    "route" => {
      resolve(&after, dest, &req["deviceToken"]).is_some_and(|d| row["deviceIndex"] == d["index"])
    }
    _ => false,
  };
  if !ok {
    return Err(io::Error::other(
      "Could not confirm the audio change; refresh and try again",
    ));
  }
  Ok(after)
}
pub fn run(args: &[OsString], pulse: Option<&mut Pulse>) -> io::Result<()> {
  let data = match args {
    [] => snapshot(pulse)?,
    [req] => change(&serde_json::from_slice(req.as_encoded_bytes())?, pulse)?,
    _ => return Err(io::Error::other("Expected at most one mixer request")),
  };
  println!("{data}");
  Ok(())
}
