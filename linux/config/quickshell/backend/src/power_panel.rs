//! The display device aggregates packs. Only expose controls and history
//! when a single present system battery accounts for that reading.
use dbus::{
  arg::{prop_cast, PropMap},
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
  Path,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
  io,
  time::{Duration, SystemTime, UNIX_EPOCH},
};

const SERVICE: &str = "org.freedesktop.UPower";
const DEVICE: &str = "org.freedesktop.UPower.Device";
const TIMEOUT: Duration = Duration::from_secs(3);
const WINDOW: u32 = 1800;
type Row = (u32, f64, u32);

#[derive(Deserialize)]
struct Request {
  device: String,
  limited: bool,
}

fn panel(path: &str, props: &PropMap) -> Value {
  let mut data = json!({});
  if prop_cast::<bool>(props, "ChargeThresholdSupported") == Some(&true) {
    if let (Some(model), Some(serial), Some(enabled)) = (
      prop_cast::<String>(props, "Model"),
      prop_cast::<String>(props, "Serial"),
      prop_cast::<bool>(props, "ChargeThresholdEnabled"),
    ) {
      let identity = json!([path, model, serial]).to_string();
      let end = prop_cast::<u32>(props, "ChargeEndThreshold").filter(|&&v| (1..100).contains(&v));
      data = json!({
        "device": format!("{:x}", Sha256::digest(identity)),
        "limited": enabled, "limit": end
      });
    }
  }
  data
}

fn samples(rows: Vec<Row>, now: i64) -> Value {
  let mut valid: Vec<_> = rows
    .into_iter()
    .filter_map(|(stamp, watts, state)| {
      let offset = i64::from(stamp) - now;
      (matches!(state, 1 | 2)
        && (-i64::from(WINDOW)..=0).contains(&offset)
        && watts.is_finite()
        && watts > 0.0)
        .then_some((offset, watts, state))
    })
    .collect();
  valid.sort_by(|a, b| a.partial_cmp(b).unwrap());
  json!(valid)
}

fn input(events: impl Iterator<Item = String>) -> Value {
  let mut sources = events.filter_map(|event| {
    let field = |key: &str| {
      event.lines().find_map(|line| {
        let (name, value) = line.strip_prefix("POWER_SUPPLY_")?.split_once('=')?;
        (name == key).then_some(value)
      })
    };
    if field("ONLINE") != Some("1") || field("SCOPE") == Some("Device") {
      return None;
    }
    let number = |key| {
      field(key)?
        .parse::<u32>()
        .ok()
        .filter(|v| *v > 0)
        .map(f64::from)
    };
    let watts = number("POWER_NOW").map(|v| v / 1e6);
    // UCSI reports the negotiated contract, not metered consumption.
    let limit = if field("NAME")?.starts_with("ucsi-source-psy-") {
      number("VOLTAGE_NOW")
        .zip(number("CURRENT_NOW"))
        .map(|(v, a)| v * a / 1e12)
    } else {
      None
    };
    match field("TYPE")? {
      "USB" | "USB_C" | "USB_PD" | "Mains" if watts.is_some() || limit.is_some() => {
        Some(json!({"watts": watts, "limit": limit}))
      }
      _ => None,
    }
  });
  match (sources.next(), sources.next()) {
    (Some(source), None) => source,
    _ => Value::Null,
  }
}

fn read(bus: &Connection, request: Option<Request>) -> Result<Value, dbus::Error> {
  let root = bus.with_proxy(SERVICE, "/org/freedesktop/UPower", TIMEOUT);
  let (paths,): (Vec<Path<'static>>,) = root.method_call(SERVICE, "EnumerateDevices", ())?;
  let mut battery = None;
  for path in paths {
    if !path.starts_with("/org/freedesktop/UPower/devices/battery_") {
      continue;
    }
    let proxy = bus.with_proxy(SERVICE, path, TIMEOUT);
    let props = proxy.get_all(DEVICE)?;
    if prop_cast::<u32>(&props, "Type") == Some(&2)
      && prop_cast::<bool>(&props, "IsPresent") == Some(&true)
      && prop_cast::<bool>(&props, "PowerSupply") == Some(&true)
    {
      if battery.is_some() {
        return Ok(json!({}));
      }
      battery = Some((proxy, props));
    }
  }
  let Some((proxy, props)) = battery else {
    return Ok(json!({}));
  };
  let mut data = panel(&proxy.path, &props);
  if let Ok(entries) = std::fs::read_dir("/sys/class/power_supply") {
    data["input"] = input(
      entries
        .flatten()
        .filter_map(|e| std::fs::read_to_string(e.path().join("uevent")).ok()),
    );
  }
  if let Some(action) = request {
    if data["device"] == action.device {
      proxy.method_call::<(), _, _, _>(DEVICE, "EnableChargeThreshold", (action.limited,))?;
      // Recheck identity and report actual state, even if the write was ignored.
      return read(bus, None);
    }
  }
  if prop_cast::<bool>(&props, "HasHistory") == Some(&true) {
    let (rows,): (Vec<Row>,) = proxy
      .method_call(DEVICE, "GetHistory", ("rate", WINDOW, 120u32))
      .unwrap_or_default();
    let now = SystemTime::now()
      .duration_since(UNIX_EPOCH)
      .unwrap_or_default();
    data["samples"] = samples(rows, now.as_secs() as i64);
  }
  Ok(data)
}

pub fn snapshot(raw: Option<&str>) -> io::Result<Value> {
  let request = raw.map(serde_json::from_str).transpose()?;
  let bus = Connection::new_system().map_err(io::Error::other)?;
  read(&bus, request).map_err(io::Error::other)
}

#[cfg(test)]
mod tests {
  use super::*;
  use dbus::arg::Variant;

  #[test]
  fn contract_is_not_draw() {
    let usb = "POWER_SUPPLY_NAME=ucsi-source-psy-1\nPOWER_SUPPLY_TYPE=USB\nPOWER_SUPPLY_ONLINE=1\nPOWER_SUPPLY_VOLTAGE_NOW=5000000\nPOWER_SUPPLY_CURRENT_NOW=3000000";
    assert_eq!(
      input([usb.into()].into_iter()),
      json!({"limit":15.0,"watts":null})
    );
    assert_eq!(
      input([usb.replace("ONLINE=1", "ONLINE=0")].into_iter()),
      Value::Null
    );
    let measured = format!("{usb}\nPOWER_SUPPLY_POWER_NOW=12000000");
    assert_eq!(input([measured].into_iter())["watts"], 12.0);
  }

  #[test]
  fn history_is_recent_sorted_and_finite() {
    let rows = vec![
      (2000, 3., 1),
      (200, 2., 2),
      (199, 1., 2),
      (2001, 2., 1),
      (400, f64::NAN, 2),
      (500, 0., 1),
      (600, 2., 4),
    ];
    assert_eq!(samples(rows, 2000), json!([[-1800, 2.0, 2], [0, 3.0, 1]]));
  }

  #[test]
  fn controls_require_support_and_follow_pack_identity() {
    let mut props = PropMap::new();
    props.insert("Model".into(), Variant(Box::new(String::from("model"))));
    props.insert("Serial".into(), Variant(Box::new(String::from("private"))));
    props.insert("ChargeThresholdEnabled".into(), Variant(Box::new(false)));
    assert_eq!(panel("BAT0", &props), json!({}));
    props.insert("ChargeThresholdSupported".into(), Variant(Box::new(true)));
    props.insert("ChargeEndThreshold".into(), Variant(Box::new(u32::MAX)));
    let first = panel("BAT0", &props);
    assert!(first["limit"].is_null());
    assert!(!first.to_string().contains("private"));
    props.insert("ChargeEndThreshold".into(), Variant(Box::new(80u32)));
    assert_eq!(panel("BAT0", &props)["limit"], 80);
    props.insert(
      "Serial".into(),
      Variant(Box::new(String::from("replacement"))),
    );
    assert_ne!(first["device"], panel("BAT0", &props)["device"]);
    assert!(serde_json::from_str::<Request>(r#"{"device":"abc","limited":1}"#).is_err());
  }
}
