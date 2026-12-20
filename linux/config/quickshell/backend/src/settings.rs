//! Portable preferences. The file format and lock name must interoperate
//! with settings.py, including concurrent edits by older desktop helpers.
use qs_backend::atomic;
use rustix::fs::{flock, FlockOperation};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
  collections::{HashMap, HashSet},
  env,
  ffi::OsString,
  fs, io,
  os::unix::process::CommandExt,
  path::PathBuf,
  process::Command,
  sync::OnceLock,
};

mod apply;
pub(crate) mod profiles;
pub(crate) use profiles::local_file;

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

pub(crate) fn home() -> io::Result<PathBuf> {
  env::var_os("HOME")
    .map(PathBuf::from)
    .ok_or_else(|| io::Error::other("Missing HOME"))
}
pub(crate) fn file() -> io::Result<PathBuf> {
  Ok(match env::var_os("DOTFILES_PREFERENCES") {
    Some(path) => path.into(),
    None => home()?.join("dotfiles/linux/config/system-settings/preferences.json"),
  })
}
pub fn load() -> io::Result<Value> {
  let data = serde_json::from_slice(&fs::read(file()?)?)?;
  validate(&data)?;
  Ok(data)
}
pub(crate) fn update(changes: Value, expected: Option<Value>) -> io::Result<Value> {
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

pub(crate) fn describe() -> io::Result<String> {
  // The build already serialized the labels and reset values.
  const FIELDS: &str = include_str!(concat!(env!("OUT_DIR"), "/fields.json"));
  Ok(format!("{{\"data\":{},\"fields\":{FIELDS}}}", load()?))
}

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
