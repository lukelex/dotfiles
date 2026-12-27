use chrono::{DateTime, Utc};
use gio::glib::{TimeType, TimeZone};
use serde_json::{json, Value};
use std::{
  fs,
  path::Path,
  sync::{Arc, Mutex},
  time::{Duration, Instant},
};

struct ZoneName {
  name: String,
  path: String,
  city: String,
}

struct Catalog {
  loaded: Instant,
  names: Arc<[ZoneName]>,
}

// Reuse the directory scan across action workers. Refresh on demand after a
// minute so package updates are picked up without polling or a shell restart.
fn catalog(root: &Path, now: Instant, cache: &mut Option<Catalog>) -> Arc<[ZoneName]> {
  if let Some(index) = cache {
    if now.duration_since(index.loaded) < Duration::from_secs(60) {
      return Arc::clone(&index.names);
    }
  }
  let mut entries = Vec::new();
  collect(root, root, &mut entries);
  let names: Arc<[ZoneName]> = entries.into();
  if !names.is_empty() {
    *cache = Some(Catalog {
      loaded: now,
      names: Arc::clone(&names),
    });
  }
  names
}

fn normalize(s: &str) -> String {
  s.to_lowercase()
    .chars()
    .filter(|c| !c.is_whitespace() && !matches!(c, '_' | '/' | '-'))
    .collect()
}

fn collect(root: &Path, dir: &Path, zones: &mut Vec<ZoneName>) {
  for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
    let path = entry.path();
    let Ok(rel) = path.strip_prefix(root) else {
      continue;
    };
    let Some(zone) = rel.to_str() else {
      continue;
    };
    if matches!(zone, "Etc" | "posix" | "right") {
      continue;
    }
    let Ok(kind) = entry.file_type() else {
      continue;
    };
    if kind.is_dir() {
      collect(root, &path, zones);
    } else if zone.contains('/') && (kind.is_file() || (kind.is_symlink() && path.is_file())) {
      zones.push(ZoneName {
        name: zone.to_owned(),
        path: normalize(zone),
        city: normalize(zone.rsplit('/').next().unwrap()),
      });
    }
  }
}

fn find<'a>(text: &str, zones: &'a [ZoneName]) -> Vec<&'a str> {
  let key = normalize(text);
  match key.as_str() {
    "" | "here" | "local" => return vec!["Local"],
    "utc" | "gmt" => return vec!["UTC"],
    _ => {}
  }
  let mut matches = Vec::new();
  for zone in zones {
    if zone.path.contains(&key) {
      let rank = if key == zone.city || key == zone.path {
        0
      } else if zone.city.starts_with(&key) {
        1
      } else {
        2
      };
      matches.push((rank, zone.name.as_str()));
    }
  }
  matches.sort_unstable();
  matches.into_iter().take(12).map(|(_, z)| z).collect()
}

fn clock(source: &str) -> Option<(u32, u32, &str, &str)> {
  let (first, rest) = source.split_once(' ').unwrap_or((source, ""));
  let (number, suffix, zone) = if first.ends_with("pm") || first.ends_with("am") {
    (&first[..first.len() - 2], &first[first.len() - 2..], rest)
  } else {
    let (next, tail) = rest.split_once(' ').unwrap_or((rest, ""));
    if matches!(next, "am" | "pm") {
      (first, next, tail)
    } else {
      (first, "", rest)
    }
  };
  let (h, m) = number.split_once(':').unwrap_or((number, "00"));
  if h.len() > 2 || m.len() != 2 || !h.bytes().chain(m.bytes()).all(|b| b.is_ascii_digit()) {
    return None;
  }
  Some((h.parse().ok()?, m.parse().ok()?, suffix, zone))
}

fn zone(name: &str) -> TimeZone {
  if name == "Local" {
    TimeZone::local()
  } else {
    TimeZone::new(Some(name))
  }
}

fn local(tz: &TimeZone, stamp: i64) -> (DateTime<Utc>, String) {
  let interval = tz.find_interval(TimeType::Universal, stamp);
  let wall = stamp + i64::from(tz.offset(interval));
  (
    DateTime::from_timestamp(wall, 0).unwrap(),
    tz.abbreviation(interval).to_string(),
  )
}

pub fn zones(text: &str, now: i64) -> Value {
  let text = text
    .to_lowercase()
    .split_whitespace()
    .collect::<Vec<_>>()
    .join(" ");
  if text.ends_with(" to") {
    return json!({"rows":[]});
  }
  let (mut source, mut target) = text.split_once(" to ").unwrap_or((&text, ""));
  if let Some(dest) = source.strip_prefix("to ") {
    source = "";
    target = dest;
  }
  if source == "now" {
    source = "";
  }
  let mut requested = None;
  if let Some((mut h, m, suffix, place)) = clock(source) {
    if h > 23 || m > 59 || (!suffix.is_empty() && !(1..=12).contains(&h)) {
      return json!({"error":"Invalid time"});
    }
    if !suffix.is_empty() {
      h = h % 12 + if suffix == "pm" { 12 } else { 0 };
    }
    requested = Some((h, m));
    source = place;
  } else if target.is_empty() {
    target = source;
    source = "";
  }
  if source.is_empty() && target.is_empty() {
    return json!({"rows":[]});
  }
  static CACHE: Mutex<Option<Catalog>> = Mutex::new(None);
  let names = catalog(
    Path::new("/usr/share/zoneinfo"),
    Instant::now(),
    &mut CACHE.lock().unwrap(),
  );
  let destinations = find(target, &names);
  let mut rows = Vec::new();
  for origin in find(source, &names) {
    let tz = zone(origin);
    let mut stamp = now;
    if let Some((h, m)) = requested {
      let wall = local(&tz, now)
        .0
        .date_naive()
        .and_hms_opt(h, m, 0)
        .unwrap()
        .and_utc()
        .timestamp();
      // Round trip offsets on both sides of any transition. A gap has no
      // valid instant and a fold has two; neither can be silently resolved.
      let mut instants = Vec::new();
      for sample in [wall - 86400, wall, wall + 86400] {
        let candidate = wall - i64::from(tz.offset(tz.find_interval(TimeType::Universal, sample)));
        if local(&tz, candidate).0.timestamp() == wall && !instants.contains(&candidate) {
          instants.push(candidate);
        }
      }
      if instants.len() != 1 {
        return json!({"error":"That time is skipped or repeated by daylight saving time"});
      }
      stamp = instants[0];
    }
    let when = local(&tz, stamp).0;
    for dest in &destinations {
      let (converted, abbr) = local(&zone(dest), stamp);
      rows.push(
        json!({"name":format!("{} {abbr}",converted.format("%Y-%m-%d %H:%M")),
        "symbol":"clock","detail":format!("{origin} {} → {dest}",when.format("%H:%M"))}),
      );
      if rows.len() == 12 {
        return json!({"rows":rows});
      }
    }
  }
  json!({"rows":rows})
}

#[test]
fn zone_names_refresh_and_retry_empty_scans() {
  let dir = tempfile::tempdir().unwrap();
  let root = dir.path();
  let mut cache = None;
  let now = Instant::now();
  assert!(catalog(root, now, &mut cache).is_empty());
  fs::create_dir(root.join("America")).unwrap();
  fs::write(root.join("America/New_York"), []).unwrap();
  let first = catalog(root, now, &mut cache);
  assert_eq!(find("new york", &first), ["America/New_York"]);
  fs::write(root.join("America/York"), []).unwrap();
  let warm = catalog(root, now + Duration::from_secs(10), &mut cache);
  assert!(Arc::ptr_eq(&first, &warm));
  let refreshed = catalog(root, now + Duration::from_secs(60), &mut cache);
  assert_eq!(
    find("york", &refreshed),
    ["America/York", "America/New_York"]
  );
  assert_eq!(find("america/new-york", &refreshed), ["America/New_York"]);
}

#[test]
fn dates_and_dst() {
  use chrono::TimeZone as _;
  let at = |q: &str, m, d| {
    zones(
      q,
      Utc
        .with_ymd_and_hms(2026, m, d, 12, 0, 0)
        .unwrap()
        .timestamp(),
    )
  };
  assert_eq!(
    at("23:30 UTC to Tokyo", 12, 31)["rows"][0]["name"],
    "2027-01-01 08:30 JST"
  );
  assert_eq!(
    at("3 pm London to UTC", 7, 5)["rows"][0]["name"],
    "2026-07-05 14:00 UTC"
  );
  for (m, d) in [(3, 29), (10, 25)] {
    assert!(at("01:30 London", m, d)["error"].is_string());
  }
}
