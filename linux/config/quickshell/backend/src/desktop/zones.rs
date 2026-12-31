use gio::glib::{TimeType, TimeZone};
use serde_json::{json, Value};
use std::{
  collections::HashMap,
  fs,
  time::{SystemTime, UNIX_EPOCH},
};

// Give the minute clock a year of transitions. No per-minute backend reads.
fn offsets(tz: &TimeZone, start: i64) -> Vec<(i64, i32)> {
  let interval = |stamp| tz.find_interval(TimeType::Universal, stamp);
  let end = start + 366 * 86400;
  let mut at = start;
  let mut changes = Vec::new();
  loop {
    let index = interval(at);
    changes.push((at, tz.offset(index)));
    if index == interval(end) {
      return changes;
    }
    let mut next = end;
    while at + 1 < next {
      let mid = at + (next - at) / 2;
      if interval(mid) == index {
        at = mid;
      } else {
        next = mid;
      }
    }
    at = next;
  }
}

pub(super) fn details(zones: &[String], current: &str) -> Value {
  let countries = fs::read_to_string("/usr/share/zoneinfo/iso3166.tab").unwrap_or_default();
  let names: HashMap<_, _> = countries
    .lines()
    .filter_map(|line| line.split_once('\t'))
    .collect();
  let table = fs::read_to_string("/usr/share/zoneinfo/zone.tab").unwrap_or_default();
  let mut labels = HashMap::new();
  for line in table.lines().filter(|s| !s.starts_with('#')) {
    let mut fields = line.split('\t');
    if let (Some(country), Some(zone)) = (fields.next(), fields.nth(1)) {
      if let Some(name) = names.get(country) {
        labels.insert(zone, *name);
      }
    }
  }
  let now = SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .unwrap_or_default()
    .as_secs() as i64;
  let mut result = json!({});
  for zone in zones.iter().map(String::as_str).chain([current]) {
    if result.get(zone).is_some() || !crate::timedated::installed_zone(zone) {
      continue;
    }
    let tz = TimeZone::new(Some(zone));
    result[zone] = json!({
      "country": labels.get(zone),
      "offsets": offsets(&tz, now - 120)
    });
  }
  result
}

#[test]
fn local_times_follow_transitions() {
  let start = 1735689600; // 2025-01-01 UTC
  assert_eq!(
    offsets(&TimeZone::new(Some("Europe/Copenhagen")), start),
    [(start, 3600), (1743296400, 7200), (1761440400, 3600)]
  );
  assert_eq!(
    offsets(&TimeZone::new(Some("Asia/Kathmandu")), start),
    [(start, 20700)]
  );
  let data = details(&["Europe/Copenhagen".into(), "../UTC".into()], "UTC");
  assert_eq!(data["Europe/Copenhagen"]["country"], "Denmark");
  assert_eq!(data["UTC"]["offsets"][0][1], 0);
  assert!(data.get("../UTC").is_none());
}
