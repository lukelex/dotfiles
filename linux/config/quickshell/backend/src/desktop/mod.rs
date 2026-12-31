mod environment;
mod firmware;
mod interface;
mod network;
mod updates;
mod users;
mod zones;
use crate::{
  query,
  systemd::{unit_files, Manager},
  timedated::{self, Change, PATH, TIME},
};
use dbus::{
  arg::{prop_cast, PropMap},
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
};
use serde_json::{json, Value};
use std::{
  env, fs, io, os::unix::fs::PermissionsExt, path::PathBuf, process::Command, time::Duration,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
fn home() -> Result<PathBuf> {
  Ok(env::var_os("HOME").ok_or("Missing HOME")?.into())
}
fn config() -> Result<PathBuf> {
  Ok(
    env::var_os("XDG_CONFIG_HOME")
      .filter(|s| !s.is_empty())
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".config")),
  )
}
fn available(name: &str) -> bool {
  env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|dir| {
    dir
      .join(name)
      .metadata()
      .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
  })
}
fn run(args: &[&str], seconds: u64, ok: &[i32]) -> Result<String> {
  let out = query::run(
    Command::new(args[0]).args(&args[1..]).env("LC_ALL", "C"),
    seconds,
    None,
  )?;
  if !out.status.code().is_some_and(|v| ok.contains(&v)) {
    let err = String::from_utf8_lossy(&out.stderr);
    return Err(
      if err.trim().is_empty() {
        format!("{} failed.", args[0])
      } else {
        err.trim().to_string()
      }
      .into(),
    );
  }
  Ok(String::from_utf8(out.stdout)?.trim().to_string())
}
fn command(args: &[&str]) -> Result<String> {
  run(args, 10, &[0])
}
fn text<'a>(args: &'a Value, key: &str) -> Result<&'a str> {
  args[key]
    .as_str()
    .ok_or_else(|| format!("Expected text for {key}").into())
}
fn boolean(args: &Value, key: &str) -> Result<bool> {
  args[key]
    .as_bool()
    .ok_or_else(|| format!("Expected boolean for {key}").into())
}

const LOCALE: &str = "org.freedesktop.locale1";
const TIMEOUT: Duration = Duration::from_secs(2);

fn clock_status(bus: &Connection) -> Option<Value> {
  let props: PropMap = bus.with_proxy(TIME, PATH, TIMEOUT).get_all(TIME).ok()?;
  let locale: Vec<String> = bus
    .with_proxy(LOCALE, "/org/freedesktop/locale1", TIMEOUT)
    .get(LOCALE, "Locale")
    .ok()?;
  Some(json!({
    "zone":prop_cast::<String>(&props,"Timezone")?,
    "ntp":prop_cast::<bool>(&props,"NTP")?,
    "canNtp":prop_cast::<bool>(&props,"CanNTP")?,
    "synced":prop_cast::<bool>(&props,"NTPSynchronized")?,
    "locale":locale.iter().find_map(|s| s.strip_prefix("LANG=")).unwrap_or_default()
  }))
}

fn date_time(action: &str, args: &Value) -> Result<Value> {
  let zones = match crate::system_read(|bus| {
    let (zones,): (Vec<String>,) = bus
      .with_proxy(TIME, PATH, TIMEOUT)
      .method_call(TIME, "ListTimezones", ())
      .ok()?;
    Some(zones)
  })
  .ok()
  .flatten()
  {
    Some(zones) => zones,
    None => command(&["timedatectl", "list-timezones", "--no-pager"])?
      .lines()
      .map(str::to_owned)
      .collect(),
  };
  let locales = command(&["locale", "-a"])?;
  let value = args["value"].as_str().unwrap_or_default();
  match action {
    "zone" if zones.iter().any(|s| s == value) => {
      timedated::set(Change::Zone(value), 50, None, || {
        run(&["timedatectl", "set-timezone", value], 50, &[0]).map(drop)
      })?;
    }
    "locale" if locales.lines().any(|s| s == value) => {
      run(
        &["localectl", "set-locale", &format!("LANG={value}")],
        50,
        &[0],
      )?;
    }
    "ntp" if args["value"].is_boolean() => {
      let enabled = boolean(args, "value")?;
      timedated::set(Change::Ntp(enabled), 50, None, || {
        run(&["timedatectl", "set-ntp", &enabled.to_string()], 50, &[0]).map(drop)
      })?;
    }
    "read" => {}
    _ => return Err("Choose an available system value.".into()),
  }
  let mut result = match crate::system_read(clock_status).ok().flatten() {
    Some(status) => status,
    None => clock_cli()?,
  };
  if args["zoneDetails"] == true {
    result["zoneDetails"] = zones::details(&zones, result["zone"].as_str().unwrap_or_default());
  }
  result["zones"] = Value::Array(zones.into_iter().map(Value::String).collect());
  result["locales"] = Value::Array(locales.lines().map(Value::from).collect());
  Ok(result)
}
fn clock_cli() -> Result<Value> {
  let status = command(&["timedatectl", "show"])?;
  let field = |key: &str| {
    status
      .lines()
      .find_map(|s| s.strip_prefix(key))
      .unwrap_or_default()
  };
  let language = command(&["localectl", "status", "--no-pager"])?;
  let locale = language
    .split_whitespace()
    .find_map(|s| s.strip_prefix("LANG="))
    .unwrap_or_default();
  Ok(json!({"locale":locale,
    "zone":field("Timezone="),"ntp":field("NTP=")=="yes","canNtp":field("CanNTP=")=="yes","synced":field("NTPSynchronized=")=="yes"}))
}

fn startup(action: &str, args: &Value) -> Result<Value> {
  let dir = config()?.join("system-settings/startup-disabled");
  let mut apps = vec![
    ("1password", "1Password"),
    ("dropbox", "Dropbox"),
    ("playerctld", "Media player controls"),
    ("seadrive-gui", "SeaDrive"),
  ];
  if env::var("XDG_SESSION_TYPE").as_deref() == Ok("x11") {
    apps.push(("flameshot", "Flameshot"));
  }
  let mut notice = String::new();
  if action == "app" {
    let key = text(args, "key")?;
    if !apps.iter().any(|(name, _)| *name == key) {
      return Err("Unknown login application.".into());
    }
    if boolean(args, "enabled")? {
      if dir.join(key).try_exists()? {
        fs::remove_file(dir.join(key))?;
      }
    } else {
      fs::create_dir_all(&dir)?;
      fs::File::create_new(dir.join(key))?;
    }
    notice.push_str("Saved for the next login.");
  }
  let units = unit_files(&["enabled", "disabled"], "*.service")
    .or_else(|_| {
      command(&[
        "systemctl",
        "--user",
        "list-unit-files",
        "--type=service",
        "--state=enabled,disabled",
        "--no-legend",
        "--no-pager",
      ])
      .map(|raw| {
        raw
          .lines()
          .filter_map(|line| {
            let mut fields = line.split_whitespace();
            Some((fields.next()?.to_owned(), fields.next()?.to_owned()))
          })
          .collect()
      })
    })
    .unwrap_or_else(|_| {
      notice.push_str(" User services unavailable.");
      Vec::new()
    });
  let services: Vec<_> = units
    .into_iter()
    .filter_map(|(name, state)| {
      (name.ends_with(".service")
        && !name.ends_with("@.service")
        && matches!(state.as_str(), "enabled" | "disabled"))
      .then(|| json!({"key":name,"label":name,"enabled":state=="enabled","available":true}))
    })
    .collect();
  if action == "service" {
    let key = text(args, "key")?;
    if !services.iter().any(|s| s["key"] == key) {
      return Err("Service no longer available.".into());
    }
    let enable = boolean(args, "enabled")?;
    if let Ok(manager) = Manager::connect() {
      manager.enable(key, enable)?;
    } else {
      command(&[
        "systemctl",
        "--user",
        if enable { "enable" } else { "disable" },
        "--",
        key,
      ])?;
    }
    let mut result = startup("read", args)?;
    if !result["services"]
      .as_array()
      .unwrap()
      .iter()
      .any(|s| s["key"] == key && s["enabled"] == enable)
    {
      return Err("Could not confirm service startup policy.".into());
    }
    result["notice"] = json!("Startup policy saved. Running services are unchanged.");
    return Ok(result);
  }
  let rows=apps.into_iter().map(|(key,label)|json!({"key":key,"label":label,"available":available(key),"enabled":!dir.join(key).exists()})).collect::<Vec<_>>();
  Ok(json!({"apps":rows,"services":services,"notice":notice}))
}
pub fn action(args: &[&str], payload: Value) -> io::Result<String> {
  dispatch(args, &payload).map_err(|e| io::Error::other(e.to_string()))
}

fn dispatch(args: &[&str], payload: &Value) -> Result<String> {
  let (page, action) = match args {
    ["desktop", "theme", op] => return interface::theme(op),
    ["desktop", "updates", "scheduled"] => {
      updates::scheduled()?;
      return Ok(String::new());
    }
    ["desktop", "appearance", "restore", mode] => {
      interface::restore(mode)?;
      return Ok(String::new());
    }
    ["desktop", "appearance", "restore"] => return Err("Missing theme".into()),
    ["desktop", page, action] => (*page, *action),
    _ => return Err("Invalid desktop action".into()),
  };
  if !payload.is_object() {
    return Err("Invalid request".into());
  }
  let result = match page {
    "date_time" => date_time(action, payload)?,
    "users" => users::handle(action, payload)?,
    "startup_apps" => startup(action, payload)?,
    "user_environment" => environment::handle(action, payload)?,
    "updates" => updates::handle(action, payload)?,
    "firmware" => firmware::handle(action, payload)?,
    "appearance" => interface::appearance(action, payload)?,
    "default_apps" => interface::defaults(action, payload)?,
    "network_settings" => network::handle(action, payload)?,
    "wifi_profiles" => network::wifi::handle(action, payload)?,
    _ => return Err("Unknown desktop page".into()),
  };
  Ok(result.to_string())
}
