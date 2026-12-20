//! One-shot settings pages. Keep GIO outside the resident shell and lock
//! processes. The request payload is a single line on stdin, never argv.
mod environment;
mod interface;
mod network;
mod updates;
use qs_backend::query;
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{self, BufRead, Read},
  os::unix::fs::PermissionsExt,
  path::PathBuf,
  process::Command,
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

fn date_time(action: &str, args: &Value) -> Result<Value> {
  let zones = command(&["timedatectl", "list-timezones", "--no-pager"])?;
  let locales = command(&["locale", "-a"])?;
  let value = args["value"].as_str().unwrap_or_default();
  match action {
    "zone" if zones.lines().any(|s| s == value) => {
      run(&["timedatectl", "set-timezone", value], 50, &[0])?;
    }
    "locale" if locales.lines().any(|s| s == value) => {
      run(
        &["localectl", "set-locale", &format!("LANG={value}")],
        50,
        &[0],
      )?;
    }
    "ntp" if args["value"].is_boolean() => {
      run(
        &["timedatectl", "set-ntp", &args["value"].to_string()],
        50,
        &[0],
      )?;
    }
    "read" => {}
    _ => return Err("Choose an available system value.".into()),
  }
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
  Ok(
    json!({"zones":zones.lines().collect::<Vec<_>>(),"locales":locales.lines().collect::<Vec<_>>(),"locale":locale,
    "zone":field("Timezone="),"ntp":field("NTP=")=="yes","canNtp":field("CanNTP=")=="yes","synced":field("NTPSynchronized=")=="yes"}),
  )
}
fn startup(action: &str, args: &Value) -> Result<Value> {
  let dir = config()?.join("system-settings/startup-disabled");
  let mut apps = vec![
    ("nm-applet", "NetworkManager applet"),
    ("1password", "1Password"),
    ("dropbox", "Dropbox"),
    ("playerctld", "Media player controls"),
    ("seadrive-gui", "SeaDrive"),
  ];
  if env::var("XDG_SESSION_TYPE").as_deref() == Ok("x11") {
    apps.extend([("flameshot", "Flameshot"), ("greenclip", "Greenclip")]);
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
  let raw = command(&[
    "systemctl",
    "--user",
    "list-unit-files",
    "--type=service",
    "--state=enabled,disabled",
    "--no-legend",
    "--no-pager",
  ])
  .unwrap_or_else(|_| {
    notice.push_str(" User services unavailable.");
    String::new()
  });
  let services: Vec<_> = raw
    .lines()
    .filter_map(|line| {
      let mut fields = line.split_whitespace();
      let (name, state) = (fields.next()?, fields.next()?);
      (name.ends_with(".service")
        && !name.ends_with("@.service")
        && matches!(state, "enabled" | "disabled"))
      .then(|| json!({"key":name,"label":name,"enabled":state=="enabled","available":true}))
    })
    .collect();
  if action == "service" {
    let key = text(args, "key")?;
    if !services.iter().any(|s| s["key"] == key) {
      return Err("Service no longer available.".into());
    }
    let enable = boolean(args, "enabled")?;
    command(&[
      "systemctl",
      "--user",
      if enable { "enable" } else { "disable" },
      "--",
      key,
    ])?;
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
fn execute() -> Result<()> {
  let mut cli = env::args().skip(1);
  let page = cli.next().ok_or("Missing page")?;
  if page == "theme" {
    return interface::theme(&cli.next().unwrap_or_else(|| "toggle".into()));
  }
  let action = cli.next().ok_or("Missing action")?;
  if page == "updates" && action == "scheduled" {
    return updates::scheduled();
  }
  if page == "appearance" && action == "restore" {
    return interface::restore(&cli.next().ok_or("Missing theme")?);
  }
  let mut line = String::new();
  io::stdin().lock().take(1024 * 1024).read_line(&mut line)?;
  let args: Value = serde_json::from_str(&line)?;
  if !args.is_object() {
    return Err("Invalid request".into());
  }
  let result = match page.as_str() {
    "date_time" => date_time(&action, &args)?,
    "startup_apps" => startup(&action, &args)?,
    "user_environment" => environment::handle(&action, &args)?,
    "updates" => updates::handle(&action, &args)?,
    "appearance" => interface::appearance(&action, &args)?,
    "default_apps" => interface::defaults(&action, &args)?,
    "network_settings" => network::handle(&action, &args)?,
    _ => return Err("Unknown desktop page".into()),
  };
  println!("{result}");
  Ok(())
}
fn main() {
  if let Err(error) = execute() {
    eprintln!("{error}");
    std::process::exit(1);
  }
}
