//! Share the shell helper's weather cache, expiry and failure cooldown. Only
//! resolve credentials when a provider request is actually necessary.
use chrono::DateTime;
use qs_backend::query;
use rustix::fs::{flock, FlockOperation};
use serde_json::{json, Value};
use std::os::unix::net::UnixStream;
use std::{
  env, fs,
  io::{self, Write},
  os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
  path::{Path, PathBuf},
  process::Command,
  sync::OnceLock,
  time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const TTL: i64 = 1200;
const RETRY: i64 = 60;
fn now() -> i64 {
  SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .unwrap_or_default()
    .as_secs() as i64
}
fn modified(path: &Path) -> i64 {
  fs::metadata(path).map_or(0, |m| m.mtime())
}
fn save(path: &Path, bytes: &[u8]) -> io::Result<()> {
  let mut tmp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
  tmp.write_all(bytes)?;
  tmp.persist(path).map_err(|e| e.error)?;
  Ok(())
}
fn active(stop: Option<&UnixStream>) -> io::Result<()> {
  use rustix::event::{poll, PollFd, PollFlags};
  if let Some(socket) = stop {
    if poll(
      &mut [PollFd::new(socket, PollFlags::IN)],
      Some(&Default::default()),
    )? != 0
    {
      return Err(io::Error::other("Action cancelled"));
    }
  }
  Ok(())
}

pub fn action(args: &[&str], stop: &UnixStream) -> io::Result<String> {
  active(Some(stop))?;
  match args {
    ["weather", "snapshot"] => read_snapshot(false, Some(stop)),
    ["weather", "snapshot", "--refresh"] => read_snapshot(true, Some(stop)),
    ["timezone", rest @ ..] => crate::timezone::action(rest, Some(stop)),
    ["quote"] => crate::lock::quote().ok_or_else(|| io::Error::other("Quote unavailable")),
    _ => Err(io::Error::other(
      "Invalid weather, timezone or quote request",
    )),
  }
}

fn credential(stop: Option<&UnixStream>) -> Vec<u8> {
  if let Ok(key) = env::var("OPEN_WEATHER_API_KEY") {
    if !key.is_empty() {
      return key.into_bytes();
    }
  }
  let mut cmd = Command::new("/usr/bin/bash");
  cmd.args(["-ec",r#"
    source "${DOTFILES:-$HOME/dotfiles}/linux/config/oprefs/op-run-args.sh"
    (( ${#OP_RUN_ARGS[@]} > 0 ))
    exec op run "${OP_RUN_ARGS[@]}" --no-masking -- /usr/bin/bash -c 'printf "%s" "${OPEN_WEATHER_API_KEY:-}"'
  "#]);
  query::run(&mut cmd, 5, stop)
    .ok()
    .filter(|o| o.status.success())
    .map(|o| o.stdout)
    .unwrap_or_default()
}

fn valid(kind: &str, v: &Value) -> bool {
  let text = |s: &Value| s.as_str().is_some_and(|t| !t.is_empty());
  if kind == "location" {
    return v["success"] != false && text(&v["city"]);
  }
  if v["cod"] != 200 && v["cod"] != "200" {
    return false;
  }
  let slot = |s: &Value| {
    let w = &s["weather"][0];
    s["dt"].as_i64().is_some()
      && ["temp", "temp_min", "temp_max"]
        .iter()
        .all(|k| s["main"][k].is_number())
      && w["id"].is_number()
      && text(&w["main"])
      && text(&w["description"])
      && matches!(
        w["icon"].as_str().unwrap_or("").as_bytes(),
        [b'0', b'1'..=b'4' | b'9', b'd' | b'n']
          | [b'1', b'0' | b'1' | b'3', b'd' | b'n']
          | [b'5', b'0', b'd' | b'n']
      )
  };
  let zone = |n: &Value| n.as_i64().is_some_and(|t| (-86400..=86400).contains(&t));
  if kind == "current" {
    slot(v)
      && text(&v["name"])
      && text(&v["sys"]["country"])
      && zone(&v["timezone"])
      && v["main"]["feels_like"].is_number()
      && v["main"]["humidity"].is_number()
      && v["wind"]["speed"].is_number()
  } else {
    zone(&v["city"]["timezone"])
      && v["list"].as_array().is_some_and(|list| {
        !list.is_empty()
          && list
            .iter()
            .all(|s| slot(s) && s["main"]["temp_min"].as_f64() <= s["main"]["temp_max"].as_f64())
      })
  }
}

struct Cache<'a> {
  dir: PathBuf,
  units: &'a str,
  stop: Option<&'a UnixStream>,
  force: bool,
  key: OnceLock<Vec<u8>>,
  missing: bool,
  failed: bool,
}
impl Cache<'_> {
  fn request(&self, kind: &str, city: &str) -> Option<Value> {
    let mut cmd = Command::new("curl");
    cmd.env_remove("OPEN_WEATHER_API_KEY").args([
      "--disable",
      "--fail",
      "--silent",
      "--connect-timeout",
      "5",
      "--max-time",
      "10",
    ]);
    let result = if kind == "location" {
      query::run(cmd.arg("https://ipwho.is"), 11, self.stop)
    } else {
      let key = self.key.get_or_init(|| credential(self.stop));
      if key.is_empty() || active(self.stop).is_err() {
        return None;
      }
      let endpoint = if kind == "current" {
        "weather"
      } else {
        "forecast"
      };
      cmd.args([
        "--get",
        "--data-urlencode",
        &format!("q={city}"),
        "--data-urlencode",
        &format!("units={}", self.units),
        "--data-urlencode",
        "appid@-",
        &format!("https://api.openweathermap.org/data/2.5/{endpoint}"),
      ]);
      query::with_input(&mut cmd, 11, key, self.stop)
    }
    .ok()?;
    if !result.status.success() {
      return None;
    }
    serde_json::from_slice(&result.stdout)
      .ok()
      .filter(|v| valid(kind, v))
  }
  fn get(&mut self, kind: &str, city: &str) -> io::Result<(Value, i64)> {
    active(self.stop)?;
    let path = self.dir.join(format!("{kind}.json"));
    let fail = path.with_extension("json.failed");
    let cached = fs::read(&path)
      .ok()
      .and_then(|s| serde_json::from_slice(&s).ok())
      .filter(|v| valid(kind, v));
    let time = if cached.is_some() { modified(&path) } else { 0 };
    let failed = fail.try_exists()?;
    if !failed && !self.force && now() - time < TTL {
      return Ok((cached.unwrap_or_default(), time));
    }
    if failed && now() - modified(&fail) < RETRY {
      self.missing |= fs::read_to_string(&fail)?.trim() == "missing-key";
    } else if let Some(data) = self.request(kind, city) {
      save(&path, &serde_json::to_vec(&data)?)?;
      if failed {
        fs::remove_file(fail)?;
      }
      return Ok((data, modified(&path)));
    } else {
      active(self.stop)?;
      let missing = kind != "location" && self.key.get().is_some_and(Vec::is_empty);
      self.missing |= missing;
      save(&fail, if missing { b"missing-key\n" } else { b"" })?;
    }
    self.failed = true;
    Ok((cached.unwrap_or_default(), time))
  }
}
fn icon(w: &Value) -> &'static str {
  let night = w["icon"].as_str().is_some_and(|s| s.ends_with('n'));
  match w["id"].as_i64() {
    Some(200..=299) => "cloud-lightning",
    Some(300..=399) => "cloud-drizzle",
    Some(500..=599) => "cloud-rain",
    Some(600..=699) => "cloud-snow",
    Some(700..=799) => "cloud-fog",
    Some(800) if night => "moon",
    Some(800) => "sun",
    Some(801) if night => "cloud-moon",
    Some(801) => "cloud-sun",
    _ => "cloud",
  }
}
fn forecast(data: &Value, now: i64, offset: i64) -> Vec<Value> {
  let today = (now + offset).div_euclid(86400) * 86400;
  let mut rows = Vec::new();
  for day in 1..=3 {
    let start = today + day * 86400;
    let mut slots: Vec<_> = data["list"]
      .as_array()
      .into_iter()
      .flatten()
      .filter_map(|s| {
        let t = s["dt"].as_i64()?.checked_add(offset)?;
        (start..start + 86400).contains(&t).then_some((t, s))
      })
      .collect();
    slots.sort_unstable_by_key(|s| s.0);
    if slots.len() != 8 || slots.windows(2).any(|s| s[1].0 - s[0].0 != 10800) {
      continue;
    }
    let sample = slots
      .iter()
      .min_by_key(|s| (s.0 - start - 43200).abs())
      .unwrap()
      .1;
    let w = &sample["weather"][0];
    let low = slots
      .iter()
      .map(|s| s.1["main"]["temp_min"].as_f64().unwrap())
      .reduce(f64::min);
    let high = slots
      .iter()
      .map(|s| s.1["main"]["temp_max"].as_f64().unwrap())
      .reduce(f64::max);
    let date = DateTime::from_timestamp(start, 0)
      .unwrap()
      .date_naive()
      .to_string();
    rows.push(json!({"date":date,"low":low,"high":high,"condition":w["main"],"icon":icon(w)}));
  }
  rows
}
pub fn snapshot(force: bool) -> io::Result<()> {
  println!("{}", read_snapshot(force, None)?);
  Ok(())
}
fn read_snapshot(force: bool, stop: Option<&UnixStream>) -> io::Result<String> {
  let dir = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .or_else(|| env::var_os("HOME").map(|p| PathBuf::from(p).join(".cache")))
    .ok_or_else(|| io::Error::other("Missing weather cache directory"))?
    .join("weather");
  fs::DirBuilder::new()
    .recursive(true)
    .mode(0o700)
    .create(&dir)?;
  let lock = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .mode(0o600)
    .open(dir.join("weather.lock"))?;
  let end = Instant::now() + Duration::from_secs(35);
  while let Err(e) = flock(&lock, FlockOperation::NonBlockingLockExclusive) {
    if e != rustix::io::Errno::AGAIN || Instant::now() >= end {
      return Err(e.into());
    }
    active(stop)?;
    std::thread::sleep(Duration::from_millis(100));
  }
  active(stop)?;
  let prefs = crate::settings::load()?;
  let p = &prefs["weather"];
  let units = p["units"].as_str().unwrap();
  let key = json!([p["locationMode"], p["city"], units]).to_string();
  let file = dir.join("preferences");
  if fs::read_to_string(&file).unwrap_or_default().trim() != key {
    if file.try_exists()? {
      for name in ["location", "current", "forecast"] {
        for suffix in [".json", ".json.failed"] {
          let path = dir.join(format!("{name}{suffix}"));
          if path.try_exists()? {
            fs::remove_file(path)?;
          }
        }
      }
    }
    save(&file, format!("{key}\n").as_bytes())?;
  }
  let mut cache = Cache {
    dir,
    units,
    stop,
    force,
    key: OnceLock::new(),
    missing: false,
    failed: false,
  };
  let (location, located) = if p["locationMode"] == "fixed" {
    let data = json!({"success":true,"city":p["city"]});
    let path = cache.dir.join("location.json");
    let bytes = serde_json::to_vec(&data)?;
    // Fixed cities are authoritative on every read. Avoid replacing an
    // identical private cache file, but repair stale or unsafe entries.
    if !fs::symlink_metadata(&path).is_ok_and(|m| {
      m.is_file()
        && m.uid() == rustix::process::getuid().as_raw()
        && m.nlink() == 1
        && m.mode() & 0o777 == 0o600
        && m.len() == bytes.len() as u64
        && fs::read(&path).is_ok_and(|old| old == bytes)
    }) {
      save(&path, &bytes)?;
    }
    (data, now())
  } else {
    cache.get("location", "")?
  };
  let city = location["city"].as_str().unwrap_or_default();
  let (c, updated) = cache.get("current", city)?;
  let (daily, predicted) = cache.get("forecast", city)?;
  let time = now();
  let offset = daily["city"]["timezone"]
    .as_i64()
    .or_else(|| c["timezone"].as_i64())
    .unwrap_or_default();
  let rows = forecast(&daily, time, offset);
  let mut errors = Vec::new();
  if cache.missing {
    errors.push("Weather API key is not configured.");
  } else if cache.failed {
    errors.push("Weather refresh failed.");
  }
  if rows.len() < 3 {
    errors.push("Incomplete forecast.");
  }
  let w = &c["weather"][0];
  let snapshot = json!({
    "available":!c.is_null(),"loading":false,"stale":!errors.is_empty() || time-located.min(updated).min(predicted)>=TTL,
    "error":errors.join(" "),"updatedAt":updated,"forecastUpdatedAt":predicted,"locationUpdatedAt":located,
    "fetchedAt":time,"cacheTtl":TTL,"retryCooldown":RETRY,"units":units,"location":location,
    "city":c["name"].as_str().unwrap_or(city),"country":c["sys"]["country"].as_str().unwrap_or_default(),
    "timezoneOffset":c["timezone"].as_i64().unwrap_or(offset),"temperature":c["main"]["temp"],
    "feelsLike":c["main"]["feels_like"],"description":w["description"].as_str().unwrap_or_default(),
    "humidity":c["main"]["humidity"],"wind":c["wind"]["speed"],"conditionCode":w["id"],
    "icon":w["icon"].as_str().unwrap_or_default(),"isDay":w["icon"].as_str().map(|s|s.ends_with('d')),
    "conditionIcon":icon(w),"forecast":rows
  });
  Ok(snapshot.to_string())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn resident_requests_validate_arguments_and_stop_on_disconnect() {
    let (client, stop) = UnixStream::pair().unwrap();
    assert_eq!(
      action(&["quote"], &stop).unwrap(),
      crate::lock::quote().unwrap()
    );
    for args in [
      &["weather", "snapshot", "refresh"][..],
      &["quote", "extra"],
      &["timezone", "apply"],
    ] {
      assert!(action(args, &stop).is_err());
    }
    drop(client);
    assert_eq!(
      action(&["weather", "snapshot"], &stop)
        .unwrap_err()
        .to_string(),
      "Action cancelled"
    );
  }
}
