use super::{available, boolean, home, run, text, Result};
use crate::{atomic, notify::Notice};
use rustix::fs::{flock, FlockOperation};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{env, fs, path::PathBuf, process::Command};

const DAY: i64 = 86400;
const WEEK: i64 = 7 * DAY;

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct State {
  checked: i64,
  attempted: i64,
  updates: Vec<Value>,
  error: String,
  manual: bool,
  muted: bool,
  snoozed: i64,
}

impl State {
  fn due(&self, now: i64) -> bool {
    !self.manual && now - self.checked >= WEEK && now - self.attempted >= 3600
  }

  fn remind(&self, now: i64, sent: i64) -> bool {
    !self.muted && !self.updates.is_empty() && now >= self.snoozed && now - sent >= DAY
  }

  fn record(&mut self, now: i64, result: Result<Vec<Value>>) {
    self.attempted = now;
    match result {
      Ok(updates) => {
        self.checked = now;
        self.error.clear();
        self.updates = updates;
      }
      Err(error) => self.error = error.to_string(),
    }
  }
}

fn parse(raw: &str) -> Result<Vec<Value>> {
  let data: Value = serde_json::from_str(raw)?;
  let mut updates = Vec::new();
  for device in data["Devices"]
    .as_array()
    .ok_or("Invalid fwupd response.")?
  {
    let id = text(device, "DeviceId")?;
    let release = &device["Releases"][0];
    let version = text(release, "Version")?;
    if id.len() != 40
      || !id.bytes().all(|b| b.is_ascii_hexdigit())
      || version.is_empty()
      || version.starts_with('-')
      || version.contains('\0')
    {
      return Err("Invalid firmware target.".into());
    }
    if matches!(device["UpdateState"].as_u64(), Some(1 | 4)) {
      continue; // Already staged or waiting for reboot.
    }
    updates.push(json!({
      "id":id, "name":text(device,"Name")?, "vendor":device["Vendor"],
      "current":device["Version"], "version":version, "flags":device["Flags"],
      "description":release["Description"], "summary":release["Summary"],
      "urgency":release["Urgency"], "size":release["Size"], "problems":device["Problems"]
    }));
  }
  Ok(updates)
}

fn list() -> Result<Vec<Value>> {
  parse(&run(
    &[
      "fwupdmgr",
      "get-updates",
      "--json",
      "--no-metadata-check",
      "--no-unreported-check",
    ],
    60,
    &[0, 2],
  )?)
}

fn install(args: &Value) -> Result<Vec<Value>> {
  let id = text(args, "id")?;
  let version = text(args, "version")?;
  if !list()?
    .iter()
    .any(|u| u["id"] == id && u["version"] == version)
  {
    return Err("Update changed or device disconnected. Check again.".into());
  }
  // Keep fwupd's interactive warnings and authorization. Never time out a flash.
  let status = Command::new("kitty")
    .args([
      "--hold",
      "fwupdmgr",
      "install",
      id,
      version,
      "--no-reboot-check",
      "--no-unreported-check",
    ])
    .status()?;
  if !status.success() {
    return Err("Firmware installer closed unsuccessfully. Check again.".into());
  }
  list()
}

pub fn handle(action: &str, args: &Value) -> Result<Value> {
  let dir = env::var_os("XDG_STATE_HOME")
    .filter(|v| !v.is_empty())
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".local/state"))
    .join("dotfiles");
  fs::create_dir_all(&dir)?;
  let path = dir.join("firmware.json");
  let stamp = dir.join("firmware-reminder");
  let lock = fs::OpenOptions::new()
    .append(true)
    .create(true)
    .open(dir.join("firmware.lock"))?;
  flock(&lock, FlockOperation::NonBlockingLockExclusive)
    .map_err(|_| "Firmware operation already in progress.")?;
  let mut state: State = match fs::read(&path) {
    Ok(bytes) => serde_json::from_slice(&bytes)?,
    Err(e) if e.kind() == std::io::ErrorKind::NotFound => State::default(),
    Err(e) => return Err(e.into()),
  };
  let now = gio::glib::DateTime::now_local()?.to_unix();
  let sent = fs::read_to_string(&stamp)
    .ok()
    .and_then(|s| s.parse().ok())
    .unwrap_or(0);
  let supported = available("fwupdmgr");
  match action {
    "read" => (),
    "check" => {
      let result = run(&["fwupdmgr", "refresh", "--json"], 120, &[0, 2]).and_then(|_| list());
      state.record(gio::glib::DateTime::now_local()?.to_unix(), result);
    }
    "install" => state.updates = install(args)?,
    "weekly" => state.manual = !boolean(args, "enabled")?,
    "daily" => state.muted = !boolean(args, "enabled")?,
    "snooze" => state.snoozed = now + WEEK,
    "resume" => state.snoozed = 0,
    "notify" => {
      if !state.remind(now, sent) {
        return Ok(Value::Null);
      }
      let count = state.updates.len();
      let body = format!(
        "{count} {} ready to review in System Settings.",
        if count == 1 {
          "update is"
        } else {
          "updates are"
        }
      );
      let mut notice = Notice::new("Firmware", "Firmware updates available");
      notice.body = &body;
      notice.actions = &["default", "Review updates", "snooze", "Snooze for a week"];
      return Ok(json!(notice.send_with_receipt(0, move || {
        let result = atomic(&stamp, &now.to_string());
        drop(lock);
        result
      })?));
    }
    _ => return Err("Unknown firmware action.".into()),
  }
  if action != "read" {
    atomic(&path, &serde_json::to_string(&state)?)?;
  }
  Ok(json!({"state":state, "due":supported && state.due(now),
    "remind":supported && state.remind(now,sent), "supported":supported,
    "installer":supported && available("kitty"), "paused":now < state.snoozed}))
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn failures_keep_results_and_retry_after_an_hour() {
    let mut s = State::default();
    s.record(WEEK, Ok(vec![json!({"name":"BIOS"})]));
    assert!(!s.due(2 * WEEK - 1));
    assert!(s.due(2 * WEEK));
    s.record(2 * WEEK, Err("offline".into()));
    assert_eq!(s.checked, WEEK);
    assert!(!s.due(2 * WEEK + 3599));
    assert!(s.due(2 * WEEK + 3600));
    assert!(s.remind(2 * WEEK, WEEK));
    assert!(!s.remind(2 * WEEK, 2 * WEEK - DAY + 1));
    s.snoozed = 3 * WEEK;
    let s: State = serde_json::from_str(&serde_json::to_string(&s).unwrap()).unwrap();
    assert!(!s.remind(3 * WEEK - 1, WEEK));
    assert!(s.remind(3 * WEEK, WEEK));
    assert!(s.due(3 * WEEK));
  }

  #[test]
  fn one_target_per_device_and_no_staged_updates() {
    let mut data = json!({"Devices":[{"DeviceId":"a".repeat(40),"Name":"BIOS",
      "Releases":[{"Version":"3"},{"Version":"2"}]}]});
    let rows = parse(&data.to_string()).unwrap();
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0]["version"], "3");
    data["Devices"][0]["UpdateState"] = json!(4);
    assert!(parse(&data.to_string()).unwrap().is_empty());
    assert!(parse(r#"{"Devices":[]}"#).unwrap().is_empty());
    assert!(parse("{}").is_err());
  }
}
