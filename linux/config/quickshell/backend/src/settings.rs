//! Portable preferences. The file format and lock name must interoperate
//! with settings.py, including concurrent edits by older desktop helpers.
use crate::atomic;
use rustix::fs::{flock, FlockOperation};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
  collections::{HashMap, HashSet},
  env, fs, io,
  path::PathBuf,
  sync::OnceLock,
};

pub mod profiles;
pub use profiles::local_file;

// Long-lived owners validate preferences too. Avoid retaining a separate
// JSON object and key strings for every field in each process.
#[derive(Deserialize)]
struct Schema<'a> {
  #[serde(borrow)]
  fields: Vec<Field<'a>>,
  #[serde(borrow)]
  notifications: HashMap<&'a str, Rule<'a>>,
}

#[derive(Deserialize)]
struct Rule<'a> {
  kind: &'a str,
  min: Option<i64>,
  max: Option<i64>,
  values: Option<Vec<Value>>,
}

#[derive(Deserialize)]
struct Field<'a> {
  key: &'a str,
  kind: &'a str,
  values: Vec<Value>,
  resettable: bool,
}

fn schema() -> &'static Schema<'static> {
  static SCHEMA: OnceLock<Schema<'static>> = OnceLock::new();
  SCHEMA.get_or_init(|| {
    serde_json::from_str(include_str!(concat!(env!("OUT_DIR"), "/schema.json"))).unwrap()
  })
}

fn object(value: &Value) -> io::Result<&serde_json::Map<String, Value>> {
  value
    .as_object()
    .ok_or_else(|| io::Error::other("Expected a settings object"))
}

fn notifications(data: &Value) -> io::Result<()> {
  for (key, v) in object(data)? {
    let invalid = || io::Error::other(format!("Invalid notification preference: {key}"));
    let rule = schema()
      .notifications
      .get(key.as_str())
      .ok_or_else(invalid)?;
    let valid = match rule.kind {
      "str" => v.is_string(),
      "int" => v
        .as_i64()
        .is_some_and(|n| n >= rule.min.unwrap_or(i64::MIN) && n <= rule.max.unwrap_or(i64::MAX)),
      "bool" => v.is_boolean(),
      "list" if key == "applications" => {
        let mut seen = HashSet::new();
        for app in v
          .as_array()
          .ok_or_else(|| io::Error::other("Invalid application preferences"))?
        {
          let name = app["appName"].as_str().unwrap_or("").trim();
          if object(app)?.len() != 4
            || name.is_empty()
            || app["key"] != name.to_lowercase()
            || !app["enabled"].is_boolean()
            || !app["sound"].is_boolean()
            || !seen.insert(app["key"].as_str().unwrap())
          {
            return Err(io::Error::other(
              "Invalid or duplicate application preference",
            ));
          }
        }
        true
      }
      _ => false,
    };
    if !valid || rule.values.as_ref().is_some_and(|items| !items.contains(v)) {
      return Err(invalid());
    }
  }
  Ok(())
}

fn validate(data: &Value) -> io::Result<()> {
  if data["version"].as_i64() != Some(1) {
    return Err(io::Error::other("Unsupported preferences version"));
  }
  let fields = &schema().fields;
  for field in fields {
    let key = &field.key;
    let (section, name) = key.split_once('.').unwrap();
    let v = &data[section][name];
    let values = &field.values;
    let valid = match field.kind {
      "timezone" => v
        .as_str()
        .is_some_and(|s| s.is_empty() || crate::timedated::installed_zone(s)),
      "boolean" => v.is_boolean(),
      "choice" => values.contains(v),
      "text" => v
        .as_str()
        .is_some_and(|s| !s.is_empty() && s.chars().count() <= 200 && !s.bytes().any(|b| b < 32)),
      "number" => v.as_f64().is_some_and(|n| {
        (matches!(name, "latitude" | "longitude" | "sensitivity") || v.is_i64())
          && (values[0].as_f64().unwrap()..=values[1].as_f64().unwrap()).contains(&n)
      }),
      _ => false,
    };
    if !valid {
      return Err(io::Error::other(format!("Invalid value for {key}")));
    }
  }
  let zones = &data["dateTime"];
  if zones["homeZone"] != "" && zones["homeZone"] == zones["awayZone"] {
    return Err(io::Error::other("Home and away time zones must differ"));
  }
  // Every required field was present; count unknown keys and empty sections too.
  let mut count = 0;
  for (section, values) in object(data)? {
    if matches!(section.as_str(), "version" | "notifications") {
      continue;
    }
    let keys = object(values)?;
    if keys.is_empty() {
      return Err(io::Error::other("Unknown preferences section"));
    }
    count += keys.len();
  }
  if count != fields.len() {
    return Err(io::Error::other("Unknown preference key"));
  }
  if data["idle"]["x11LockSeconds"].as_i64().unwrap() % 60 != 0 {
    return Err(io::Error::other(
      "X11 lock delay must be a whole number of minutes",
    ));
  }
  let levels = [
    "lowThreshold",
    "criticalThreshold",
    "urgentThreshold",
    "finalThreshold",
  ]
  .map(|key| data["power"][key].as_i64().unwrap());
  if levels.windows(2).any(|pair| pair[0] <= pair[1]) {
    return Err(io::Error::other(
      "Battery thresholds must descend: low > critical > urgent > final",
    ));
  }
  let wifi = &data["connectivity"];
  if wifi["recoveryThreshold"].as_i64() <= wifi["weakThreshold"].as_i64() {
    return Err(io::Error::other(
      "Wi-Fi recovery threshold must be greater than the weak threshold",
    ));
  }
  notifications(&data["notifications"])
}

pub fn home() -> io::Result<PathBuf> {
  env::var_os("HOME")
    .map(PathBuf::from)
    .ok_or_else(|| io::Error::other("Missing HOME"))
}
pub fn file() -> io::Result<PathBuf> {
  Ok(match env::var_os("DOTFILES_PREFERENCES") {
    Some(path) => path.into(),
    None => home()?.join("dotfiles/linux/config/system-settings/preferences.json"),
  })
}
pub fn load() -> io::Result<Value> {
  parse(&fs::read(file()?)?)
}

fn parse(bytes: &[u8]) -> io::Result<Value> {
  let mut data: Value = serde_json::from_slice(bytes)?;
  if data.is_object() && data.get("dateTime").is_none() {
    data["dateTime"] = json!({"homeZone":"","awayZone":""});
  }
  validate(&data)?;
  Ok(data)
}
#[test]
fn timezone_presets() {
  let mut data: Value =
    serde_json::from_str(include_str!("../../../system-settings/preferences.json")).unwrap();
  data.as_object_mut().unwrap().remove("dateTime");
  let mut data = parse(&serde_json::to_vec(&data).unwrap()).unwrap();
  assert_eq!(data["dateTime"], json!({"homeZone":"","awayZone":""}));
  data["dateTime"]["homeZone"] = json!("Europe/Oslo");
  data["dateTime"]["awayZone"] = json!("Asia/Tokyo");
  validate(&data).unwrap();
  for invalid in ["Europe/Oslo", "../UTC", "Missing/City", "zone.tab"] {
    data["dateTime"]["awayZone"] = json!(invalid);
    assert!(validate(&data).is_err());
  }
  data["dateTime"]["awayZone"] = json!("");
  validate(&data).unwrap();
}

pub fn update(changes: Value, expected: Option<Value>) -> io::Result<Value> {
  let changes = object(&changes)?;
  let lock =
    PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into())).join(format!(
      "dotfiles-settings-{}.lock",
      rustix::process::getuid().as_raw()
    ));
  let guard = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .open(lock)?;
  flock(&guard, FlockOperation::LockExclusive)?;
  let mut data = load()?;
  let previous = expected.as_ref().map(object).transpose()?;
  if previous.is_some_and(|prev| prev.len() != changes.len()) {
    return Err(io::Error::other(
      "Expected values must match the edited keys",
    ));
  }
  for (key, value) in changes {
    let (section, name) = key
      .split_once('.')
      .filter(|(s, n)| !n.contains('.') && data[*s].is_object())
      .ok_or_else(|| io::Error::other("Expected section.key names"))?;
    if let Some(prev) = previous {
      let old = prev
        .get(key)
        .ok_or_else(|| io::Error::other("Expected values must match the edited keys"))?;
      let current = &data[section][name];
      if old != current
        && !(old.is_number() && current.is_number() && old.as_f64() == current.as_f64())
      {
        return Err(io::Error::other(
          "This setting changed elsewhere. Review the current value and try again.",
        ));
      }
    }
    if key == "wallpaper.folder" && value.is_string() {
      let folder = value.as_str().unwrap().replace("\\ ", " ");
      let home = home()?;
      let relative = folder
        .strip_prefix(home.to_string_lossy().as_ref())
        .filter(|s| s.is_empty() || s.starts_with('/'));
      data[section][name] = json!(relative.map(|s| format!("~{s}")).unwrap_or(folder));
    } else {
      data[section][name] = value.clone();
    }
  }
  validate(&data)?;
  atomic(
    &file()?,
    &format!("{}\n", serde_json::to_string_pretty(&data)?),
  )?;
  Ok(data)
}

pub fn describe() -> io::Result<String> {
  Ok(description(load()?))
}

fn description(data: Value) -> String {
  // The build already serialized the labels and reset values.
  const FIELDS: &str = include_str!(concat!(env!("OUT_DIR"), "/fields.json"));
  format!("{{\"data\":{data},\"fields\":{FIELDS}}}")
}

/// Only a client acknowledging this subscription's last successful read can
/// reuse its fields or data. Always read the file, including after errors.
#[derive(Default)]
pub struct Descriptions(Option<(u64, [u8; 32])>);

impl Descriptions {
  pub fn read(&mut self, id: u64, previous: Option<u64>) -> io::Result<String> {
    use sha2::{Digest, Sha256};
    let bytes = fs::read(file()?)?;
    let digest: [u8; 32] = Sha256::digest(&bytes).into();
    let text = match self.0 {
      Some((last, old)) if Some(last) == previous => {
        if old == digest {
          String::new()
        } else {
          format!("{{\"data\":{},\"reuseFields\":true}}", parse(&bytes)?)
        }
      }
      _ => description(parse(&bytes)?),
    };
    self.0 = Some((id, digest));
    Ok(text)
  }
}
