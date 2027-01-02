//! Open-Meteo snapshot shared with the lock screen and night mode.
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

fn condition(code: &Value, day: bool) -> Option<(&'static str, &'static str)> {
  Some(match code.as_i64()? {
    0 => ("Clear sky", if day { "sun" } else { "moon" }),
    1 | 2 => (
      if code == 1 {
        "Mainly clear"
      } else {
        "Partly cloudy"
      },
      if day { "cloud-sun" } else { "cloud-moon" },
    ),
    3 => ("Overcast", "cloud"),
    45 | 48 => ("Fog", "cloud-fog"),
    51 | 53 | 55 => ("Drizzle", "cloud-drizzle"),
    56 | 57 => ("Freezing drizzle", "cloud-drizzle"),
    61 | 63 | 65 => ("Rain", "cloud-rain"),
    66 | 67 => ("Freezing rain", "cloud-rain"),
    71 | 73 | 75 | 77 => ("Snow", "cloud-snow"),
    80..=82 => ("Rain showers", "cloud-rain"),
    85 | 86 => ("Snow showers", "cloud-snow"),
    95 => ("Thunderstorm", "cloud-lightning"),
    96 | 99 => ("Thunderstorm with hail", "cloud-lightning"),
    _ => return None,
  })
}

fn valid_location(v: &Value) -> bool {
  v["success"] != false
    && v["city"].as_str().is_some_and(|x| !x.trim().is_empty())
    && v["latitude"].as_f64().is_some_and(|x| x.abs() <= 90.)
    && v["longitude"].as_f64().is_some_and(|x| x.abs() <= 180.)
}

fn local_day(time: i64, offset: i64) -> Option<chrono::NaiveDate> {
  Some(DateTime::from_timestamp(time.checked_add(offset)?, 0)?.date_naive())
}

// Open-Meteo labels precipitation with the end of the preceding hour.
// Include the current interval and the one ending at city-local midnight.
fn remaining_peak(hourly: &Value, time: i64, offset: i64) -> Option<(f64, i64)> {
  let times = hourly["time"].as_array()?;
  let next = time + 3600 - (time + offset).rem_euclid(3600);
  let midnight = time + 86400 - (time + offset).rem_euclid(86400);
  let first = times.iter().position(|t| t.as_i64() == Some(next))?;
  let mut peak = None;
  for (index, end) in (next..=midnight).step_by(3600).enumerate() {
    let i = first + index;
    if times.get(i)?.as_i64()? != end {
      return None;
    }
    let probability = hourly["precipitation_probability"][i].as_f64()?;
    if !(0.0..=100.0).contains(&probability) {
      return None;
    }
    if peak.map_or(true, |(best, _)| probability > best) {
      peak = Some((probability, end));
    }
  }
  peak
}

fn normalize(data: &Value, location: &Value) -> Option<Value> {
  let offset = data["utc_offset_seconds"].as_i64()?;
  let c = &data["current"];
  let d = &data["daily"];
  let day = match c["is_day"].as_i64()? {
    0 => false,
    1 => true,
    _ => return None,
  };
  let (description, icon) = condition(&c["weather_code"], day)?;
  if !(-86400..=86400).contains(&offset)
    || !c["temperature_2m"].is_number()
    || !c["apparent_temperature"].is_number()
    || !(0.0..=100.0).contains(&c["relative_humidity_2m"].as_f64()?)
    || c["wind_speed_10m"].as_f64()? < 0.
  {
    return None;
  }
  let today = local_day(c["time"].as_i64()?, offset)?;
  let mut rows = Vec::new();
  for i in 0usize..4 {
    let date = local_day(d["time"][i].as_i64()?, offset)?;
    let low = d["temperature_2m_min"][i].as_f64()?;
    let high = d["temperature_2m_max"][i].as_f64()?;
    if low > high || date != today.checked_add_days(chrono::Days::new(i as u64))? {
      return None;
    }
    let (label, symbol) = condition(&d["weather_code"][i], true)?;
    let precipitation = d["precipitation_probability_max"][i]
      .as_f64()
      .filter(|p| (0.0..=100.0).contains(p));
    rows.push(json!({
      "date": date.to_string(), "low": low, "high": high, "condition": label,
      "icon": symbol, "precipitationProbability": precipitation
    }));
  }
  // Keep the shared cache fields read by both session lockers and night mode.
  Some(json!({
    "location": location, "timezone": offset, "forecast": rows,
    "hourly": data["hourly"],
    "main": {
      "temp": c["temperature_2m"], "feels_like": c["apparent_temperature"],
      "humidity": c["relative_humidity_2m"]
    },
    "sys": {"sunrise": d["sunrise"][0].as_i64(), "sunset": d["sunset"][0].as_i64()},
    "weather": [{"description": description, "icon": icon, "id": c["weather_code"]}],
    "isDay": day, "wind": {"speed": c["wind_speed_10m"]}
  }))
}

fn valid_current(v: &Value) -> bool {
  valid_location(&v["location"])
    && v["timezone"]
      .as_i64()
      .is_some_and(|s| (-86400..=86400).contains(&s))
    && v["main"]["temp"].is_number()
    && v["main"]["feels_like"].is_number()
    && v["main"]["humidity"].is_number()
    && v["wind"]["speed"].is_number()
    && v["weather"][0]["description"].is_string()
    && v["weather"][0]["icon"].is_string()
    && v["forecast"].as_array().is_some_and(|rows| {
      rows.len() == 4
        && rows.iter().all(|row| {
          row["date"]
            .as_str()
            .is_some_and(|date| date.parse::<chrono::NaiveDate>().is_ok())
            && row["low"]
              .as_f64()
              .zip(row["high"].as_f64())
              .is_some_and(|(l, h)| l <= h)
            && row["condition"].is_string()
            && row["icon"].is_string()
        })
    })
}

struct Cache<'a> {
  dir: PathBuf,
  units: &'a str,
  stop: Option<&'a UnixStream>,
  force: bool,
  fixed: Option<&'a str>,
  failure: String,
}
impl Cache<'_> {
  fn request(&self, kind: &str, location: &Value) -> Result<Value, &'static str> {
    let mut cmd = Command::new("curl");
    cmd.args([
      "--disable",
      "--fail",
      "--silent",
      "--connect-timeout",
      "5",
      "--max-time",
      "10",
      "--get",
    ]);
    if kind == "location" {
      if let Some(city) = self.fixed {
        let (name, country) = city.split_once(',').unwrap_or((city, ""));
        cmd.args([
          "--data-urlencode",
          &format!("name={}", name.trim()),
          "--data",
          "count=1",
        ]);
        if !country.trim().is_empty() {
          cmd.args([
            "--data-urlencode",
            &format!("countryCode={}", country.trim().to_uppercase()),
          ]);
        }
        cmd.arg("https://geocoding-api.open-meteo.com/v1/search");
      } else {
        cmd.arg("https://ipwho.is");
      }
    } else {
      debug_assert!(valid_location(location));
      let units = if self.units == "imperial" {
        "temperature_unit=fahrenheit&wind_speed_unit=mph"
      } else {
        "wind_speed_unit=ms"
      };
      cmd.args([
        "--data", &format!("latitude={}&longitude={}", location["latitude"], location["longitude"]),
        "--data", "current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m",
        "--data", "hourly=precipitation_probability",
        "--data", "daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max",
        "--data", "timezone=auto&timeformat=unixtime&forecast_days=4",
        "--data", units,
        "https://api.open-meteo.com/v1/forecast",
      ]);
    }
    let result = query::run(&mut cmd, 11, self.stop).map_err(|_| "unavailable")?;
    if !result.status.success() {
      // A DNS, connection or timeout error doesn't establish that the city is invalid.
      return Err(match result.status.code() {
        Some(6 | 7 | 28) => "unavailable",
        _ => "provider",
      });
    }
    let data: Value = serde_json::from_slice(&result.stdout).map_err(|_| "provider")?;
    if kind != "location" {
      return normalize(&data, location).ok_or("provider");
    }
    let v = if self.fixed.is_some() {
      // Open-Meteo omits results for a successful search with no matches.
      if data["results"].as_array().is_some_and(Vec::is_empty)
        || (data["generationtime_ms"].is_number() && data.get("results").is_none())
      {
        return Err("cityNotFound");
      }
      &data["results"][0]
    } else {
      &data
    };
    let name = if self.fixed.is_some() { "name" } else { "city" };
    let loc = json!({
      "city": v[name], "country_code": v["country_code"],
      "latitude": v["latitude"], "longitude": v["longitude"]
    });
    if v["success"] == false || !valid_location(&loc) {
      return Err(if self.fixed.is_none() {
        "automaticLocation"
      } else {
        "provider"
      });
    }
    Ok(loc)
  }
  fn get(&mut self, kind: &str, location: &Value) -> io::Result<(Value, i64)> {
    active(self.stop)?;
    let path = self.dir.join(format!("{kind}.json"));
    let fail = path.with_extension("json.failed");
    let cached = fs::read(&path)
      .ok()
      .and_then(|s| serde_json::from_slice(&s).ok())
      .filter(|v: &Value| {
        if kind == "location" {
          valid_location(v)
        } else {
          valid_current(v)
        }
      });
    let time = if cached.is_some() { modified(&path) } else { 0 };
    let failed = fail.try_exists()?;
    if kind == "location" && self.fixed.is_some() && !self.force && !failed {
      if let Some(value) = cached.as_ref() {
        return Ok((value.clone(), now()));
      }
    }
    let matches = kind == "location" || cached.as_ref().is_some_and(|v| v["location"] == *location);
    if matches && !failed && !self.force && now() - time < TTL {
      return Ok((cached.unwrap_or_default(), time));
    }
    if kind == "current" && location.is_null() {
      return Ok((cached.unwrap_or_default(), time));
    }
    if failed && now() - modified(&fail) < RETRY {
      self.failure = fs::read_to_string(&fail).unwrap_or_default();
      if self.failure.is_empty() {
        self.failure = "provider".into();
      }
    } else {
      match self.request(kind, location) {
        Ok(data) => {
          save(&path, &serde_json::to_vec(&data)?)?;
          if failed {
            fs::remove_file(fail)?;
          }
          return Ok((data, modified(&path)));
        }
        Err(reason) => {
          active(self.stop)?;
          save(&fail, reason.as_bytes())?;
          self.failure = reason.into();
        }
      }
    }
    Ok((cached.unwrap_or_default(), time))
  }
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
  let key = json!([p["locationMode"], p["city"], units, "open-meteo"]).to_string();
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
    fixed: if p["locationMode"] == "fixed" {
      p["city"].as_str()
    } else {
      None
    },
    failure: String::new(),
  };
  let (location, located) = cache.get("location", &Value::Null)?;
  let (c, updated) = cache.get("current", &location)?;
  let location = if c.is_null() {
    &location
  } else {
    &c["location"]
  };
  let time = now();
  let offset = c["timezone"].as_i64().unwrap_or_default();
  let today = local_day(time, offset).unwrap().to_string();
  let days = c["forecast"].as_array().into_iter().flatten();
  let current_day = days
    .clone()
    .find(|r| r["date"] == today)
    .unwrap_or(&Value::Null);
  let rows: Vec<_> = days
    .filter(|r| r["date"].as_str().is_some_and(|date| date > today.as_str()))
    .take(3)
    .collect();
  let mut errors = Vec::new();
  if !cache.failure.is_empty() {
    errors.push("Weather refresh failed.");
  }
  if rows.len() < 3 {
    errors.push("Incomplete forecast.");
  }
  let w = &c["weather"][0];
  let peak = remaining_peak(&c["hourly"], time, offset);
  let peak_hour = peak.map(|(_, end)| (end + offset - 3600).rem_euclid(86400) / 3600);
  let snapshot = json!({
    "locationMode":p["locationMode"],
    "failure":cache.failure,
    "available":!c.is_null(),"loading":false,"stale":!errors.is_empty() || time-located.min(updated)>=TTL,
    "error":errors.join(" "),"updatedAt":updated,"forecastUpdatedAt":updated,"locationUpdatedAt":located,
    "fetchedAt":time,"cacheTtl":TTL,"retryCooldown":RETRY,"units":units,"location":location,
    "city":location["city"].as_str().unwrap_or_default(),"country":location["country_code"].as_str().unwrap_or_default(),
    "timezoneOffset":offset,"temperature":c["main"]["temp"],
    "low":current_day["low"],"high":current_day["high"],
    "precipitationProbability":peak.map(|(probability, _)| probability),
    "precipitationHour":peak_hour,"precipitationUntil":peak.map(|(_, end)| end),
    "feelsLike":c["main"]["feels_like"],"description":w["description"].as_str().unwrap_or_default(),
    "humidity":c["main"]["humidity"],"wind":c["wind"]["speed"],"conditionCode":w["id"],
    "icon":w["icon"].as_str().unwrap_or_default(),"isDay":c["isDay"],
    "conditionIcon":w["icon"],"forecast":rows
  });
  Ok(snapshot.to_string())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn remaining_precipitation_uses_city_hours_and_rechecks_cached_data() {
    let offset = 19800;
    let midnight = 86400 - offset;
    let hourly = json!({
      "time": [midnight-7200, midnight-3600, midnight, midnight+3600],
      "precipitation_probability": [95, 40, 0, 100]
    });
    assert_eq!(
      remaining_peak(&hourly, midnight - 5400, offset),
      Some((40., midnight - 3600))
    );
    assert_eq!(
      remaining_peak(&hourly, midnight - 3600, offset),
      Some((0., midnight))
    );
    assert_eq!(remaining_peak(&hourly, midnight, offset), None);
    for invalid in [Value::Null, json!(101), json!(-1)] {
      let mut incomplete = hourly.clone();
      incomplete["precipitation_probability"][2] = invalid;
      assert_eq!(remaining_peak(&incomplete, midnight - 5400, offset), None);
    }
  }

  #[test]
  fn wmo_icons_distinguish_night_and_precipitation() {
    for (code, day, expected) in [
      (0, true, "sun"),
      (0, false, "moon"),
      (2, false, "cloud-moon"),
      (3, true, "cloud"),
      (48, true, "cloud-fog"),
      (56, true, "cloud-drizzle"),
      (67, true, "cloud-rain"),
      (86, false, "cloud-snow"),
      (99, false, "cloud-lightning"),
    ] {
      assert_eq!(condition(&json!(code), day).unwrap().1, expected);
    }
    assert!(condition(&json!(999), true).is_none());
  }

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
