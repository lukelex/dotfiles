//! Release-only comparisons. Always build the pinned revision from Git.
use super::super::{clouds, fog, rain_history, snow, Request};
use super::{measure, Frame};
use serde_json::json;
use std::{
  fs,
  path::{Path, PathBuf},
  process::{Command, Stdio},
};

const FIXED: &str = "c812e664f5d8f8e9c5ca2abc34ba3b4489938341";
const SIZES: [(u32, u32); 3] = [(1920, 1080), (3840, 2160), (5120, 1440)];

fn daily_frames(source: &str, ambient: bool, start: i64, latitude: f64) -> usize {
  use super::super::{next_frame, solar};
  let mut r: Request = serde_json::from_value(json!({
    "source":source, "time":start, "latitude":latitude, "longitude":0,
    "scheduled":true, "preview":false, "ambient":ambient
  }))
  .unwrap();
  let mut count = 0;
  while r.time < start + 86_400_000 {
    let next = next_frame(&r, solar(&r, r.time).unwrap().0).unwrap();
    assert!(
      next > r.time && count < 1440,
      "invalid schedule for {source:?}"
    );
    count += 1;
    r.time = next;
  }
  count
}

#[test]
fn daylight_budget_daily_frames() {
  // Counts from c812e664: normal, ambient water, ambient aurora.
  // Keep the scene groups independent of the renderer's current shore rules.
  for (date, lat, limits) in [
    ("2026-03-20", 45., [361, 382, 443]),
    ("2026-06-21", 0., [305, 326, 389]),
    ("2026-06-21", 68., [605, 605, 605]),
    ("2026-12-21", 68., [512, 544, 644]),
    ("2026-12-21", -45., [415, 427, 463]),
  ] {
    let start = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d")
      .unwrap()
      .and_hms_opt(0, 0, 0)
      .unwrap()
      .and_utc()
      .timestamp_millis();
    for source in super::super::SCENES {
      let ambient_limit = match source {
        "scene:lofoten" | "scene:jokulsarlon" => limits[2],
        "" | "scene:anse" | "scene:iguazu" | "scene:fuji" | "scene:reynisfjara"
        | "scene:bora-bora" | "scene:milford" | "scene:highlands" | "scene:patagonia"
        | "scene:algonquin" | "scene:geiranger" => limits[1],
        _ => limits[0],
      };
      for (ambient, limit) in [(false, limits[0]), (true, ambient_limit)] {
        let count = daily_frames(source, ambient, start, lat);
        assert!(
          count <= limit,
          "{source:?} {date} latitude={lat} ambient={ambient}: {count} frames exceeds {limit}"
        );
      }
    }
  }
}

// Use the same observations and cache writers as the scheduled renderer.
// Previous observations are prepared outside the timed process.
fn weather_cases(source: &str) -> Vec<(&'static str, serde_json::Value, &'static str)> {
  let mut cases = vec![];
  let mut add = |name, hour: i64, icon: &str, temp: i32, previous| {
    let time = 1782043200000_i64 + hour * 3600000;
    cases.push((
      name,
      json!({
        "source":source, "scheduled":true, "preview":false, "time":time,
        "latitude":45, "longitude":0, "weather":icon,
        "temperatureC":temp, "humidity":95, "observation":[time/1000 - 600, "Test"]
      }),
      previous,
    ));
  };
  match source {
    "" => {
      add("fog", -4, "cloud-fog", 5, "");
      add("inversion", -7, "sun", 2, "");
      add("clouds-clearing", -4, "sun", 18, "cloud");
    }
    "scene:fuji" => {
      add("lightning", -12, "cloud-lightning", 16, "");
      add("snow", 0, "cloud-snow", -8, "cloud-snow");
      add("pillar", -7, "sun", -12, "");
    }
    "scene:milford" => {
      add("mist", -4, "sun", 7, "cloud-fog");
      add("rainbow", -6, "sun", 15, "cloud-rain");
    }
    "scene:bora-bora" => {
      add("rain", 0, "cloud-rain", 26, "");
      add("clouds-forming", -4, "cloud", 26, "sun");
    }
    "scene:lofoten" | "scene:jokulsarlon" => add("aurora", 60, "moon", 8, ""),
    _ => (),
  }
  cases
}

fn seed_weather(cache: &Path, request: &serde_json::Value, previous: &str) {
  let dir = cache.join("qs-daylight");
  fs::create_dir_all(&dir).unwrap();
  let mut r: Request = serde_json::from_value(request.clone()).unwrap();
  r.time -= 1_200_000;
  r.observation.as_mut().unwrap().0 -= 1200;
  r.weather = previous.into();
  rain_history(&r, &dir);
  snow::load(&r, &dir);
  fog::remaining(&r, &dir);
  clouds::load(&r, &dir);
}

#[test]
fn weather_cases_activate_the_expected_effects() {
  use super::super::{solar, sun_pillar, Terrain, Weather, SCENES};
  let mut count = 0;
  for source in SCENES {
    for (name, request, previous) in weather_cases(source) {
      let cache = tempfile::tempdir().unwrap();
      let dir = cache.path().join("qs-daylight");
      fs::create_dir_all(&dir).unwrap();
      if !previous.is_empty() {
        seed_weather(cache.path(), &request, previous);
      }
      let r: Request = serde_json::from_value(request).unwrap();
      let (alt, hour) = solar(&r, r.time).unwrap();
      let terrain = Terrain::new(source);
      let weather = Weather::from_icon(&r.weather);
      let cover = clouds::load(&r, &dir).unwrap();
      let direct = 1. - cover;
      let active = match name {
        "fog" => weather.fog > 0.,
        "rain" => weather.rain > 0.,
        "lightning" => {
          super::super::lightning::Storm::new(
            &r.weather,
            terrain,
            &super::super::View::new(160, 90, terrain),
            160,
            0.,
          )
          .is_some()
            && alt < 0.
        }
        "snow" => weather.snow && snow::load(&r, &dir).unwrap().open > 0.15,
        "mist" => fog::remaining(&r, &dir) > 0.,
        "inversion" => fog::inversion(&r, terrain, alt, hour, direct) > 0.,
        "pillar" => sun_pillar(&r, alt, direct) > 0.,
        "rainbow" => rain_history(&r, &dir).1 > 0. && alt > 0. && alt < 32.,
        "clouds-clearing" | "clouds-forming" => cover > 0. && cover < 0.88,
        "aurora" => !terrain.aurora(alt, direct, 1., r.time, 64).is_empty(),
        _ => panic!("missing activation check for {name}"),
      };
      assert!(active, "{source} {name} at altitude {alt}, cover {cover}");
      count += 1;
    }
  }
  assert_eq!(count, 12);
}

// Read only at replay boundaries. This includes the display and every other
// application, so it is diagnostic and cannot decide a renderer regression.
fn battery_uwh(dir: &Path) -> u64 {
  let read = |name| fs::read_to_string(dir.join(name)).unwrap();
  assert_eq!(
    read("status").trim(),
    "Discharging",
    "battery must be discharging"
  );
  read("energy_now").trim().parse().unwrap()
}

#[test]
#[ignore = "replay weather frames with optional whole-system discharge readings"]
fn weather_replay() {
  let battery = std::env::var_os("DAYLIGHT_BATTERY").map(PathBuf::from);
  let bin = Path::new("target/release/qs-wallpaper");
  let start = std::time::Instant::now();
  let before = battery.as_deref().map(battery_uwh);
  let mut total = 0;
  let mut frames = 0;
  let mut peak = 0;
  println!("scene,case,width,pass,cpu_us,rss_kib");
  for source in super::super::SCENES {
    for (case, mut request, previous) in weather_cases(source) {
      for (w, h) in SIZES {
        let cache = tempfile::tempdir().unwrap();
        request["displays"] = json!([{"name":"TEST","width":w,"height":h}]);
        let payload = request.to_string();
        for pass in 0..3 {
          if !previous.is_empty() {
            seed_weather(cache.path(), &request, previous);
          }
          let frame = measure(bin, cache.path(), &payload);
          assert!(frame.next > request["time"].as_i64().unwrap());
          let scene = source.strip_prefix("scene:").unwrap_or("alpine");
          println!(
            "{scene},{case},{w},{pass},{},{}",
            frame.cpu_us, frame.rss_kib
          );
          total += frame.cpu_us;
          peak = peak.max(frame.rss_kib);
          frames += 1;
        }
      }
    }
  }
  let elapsed = start.elapsed();
  println!("{frames} frames in {elapsed:?}, {total} CPU us, {peak} KiB peak RSS");
  if let (Some(dir), Some(initial)) = (battery, before) {
    let used = initial
      .checked_sub(battery_uwh(&dir))
      .expect("battery energy increased");
    println!("Whole-system discharge: {used} µWh");
  }
}

fn release(dir: &Path, target: &Path, dest: &Path) {
  let status = Command::new(env!("CARGO"))
    .current_dir(dir)
    .args([
      "build",
      "--locked",
      "--release",
      "--bin",
      "qs-wallpaper",
      "--target-dir",
    ])
    .arg(target)
    .status()
    .unwrap();
  assert!(
    status.success(),
    "release build failed in {}",
    dir.display()
  );
  fs::copy(target.join("release/qs-wallpaper"), dest).unwrap();
}

fn checkout(root: &Path, revision: &str) -> PathBuf {
  let dir = root.join(revision);
  fs::create_dir(&dir).unwrap();
  let mut archive = Command::new("git")
    .current_dir("../..")
    .args([
      "archive",
      revision,
      "quickshell",
      "system-settings/schema.json",
      "hypr/lock-quotes.txt",
    ])
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  // Use fresh mtimes: Cargo shares the dependency cache between revisions.
  let status = Command::new("tar")
    .current_dir(&dir)
    .arg("-xm")
    .stdin(archive.stdout.take().unwrap())
    .status()
    .unwrap();
  assert!(archive.wait().unwrap().success() && status.success());
  dir.join("quickshell")
}

fn timers(dir: &Path) -> Vec<String> {
  let mut blocks = vec![];
  let files = fs::read_dir(dir)
    .unwrap()
    .map(|entry| entry.unwrap().path());
  for path in files.chain([dir.join("plugins/Wallpapers.qml")]) {
    let name = path.file_name().unwrap().to_str().unwrap();
    if !name.ends_with(".qml") || !(name.starts_with("Wallpaper") || name.starts_with("Daylight")) {
      continue;
    }
    let source = fs::read_to_string(&path).unwrap();
    for line in source
      .lines()
      .filter(|s| s.contains("property bool scheduled:"))
    {
      blocks.push(line.trim().into());
    }
    let compact: String = source.split_whitespace().collect();
    for timer in compact.split("Timer{").skip(1) {
      let mut depth = 1;
      for (i, c) in timer.char_indices() {
        match c {
          '{' => depth += 1,
          '}' => depth -= 1,
          _ => (),
        }
        if depth == 0 {
          blocks.push(format!("{name}:{}", &timer[..i]));
          break;
        }
      }
      assert_eq!(depth, 0, "unclosed timer in {name}");
    }
  }
  blocks.sort();
  blocks
}

fn median(mut values: Vec<f64>) -> f64 {
  values.sort_by(f64::total_cmp);
  let mid = values.len() / 2;
  (values[mid] + values[(values.len() - 1) / 2]) / 2.
}

fn within_budget(samples: &[(Frame, Frame)]) -> bool {
  let cpu = median(
    samples
      .iter()
      .map(|(a, b)| b.cpu_us as f64 / a.cpu_us as f64)
      .collect(),
  );
  let rss = median(
    samples
      .iter()
      .map(|(a, b)| (b.rss_kib - a.rss_kib) as f64)
      .collect(),
  );
  println!("CPU {:+.2}%, peak RSS {rss:+.0} KiB", (cpu - 1.) * 100.);
  cpu <= 1.05 && rss <= 2048. && samples.iter().all(|(a, b)| b.next >= a.next)
}

#[test]
fn cumulative_limits_do_not_compound() {
  let fixed = Frame {
    cpu_us: 100_000,
    rss_kib: 40_000,
    next: 900_000,
  };
  let previous = Frame {
    cpu_us: 105_000,
    rss_kib: 42_048,
    ..fixed
  };
  assert!(within_budget(&[(fixed, previous)]));
  for candidate in [
    Frame {
      cpu_us: 105_001,
      ..previous
    },
    Frame {
      rss_kib: 42_049,
      ..previous
    },
  ] {
    assert!(within_budget(&[(previous, candidate)]));
    assert!(!within_budget(&[(fixed, candidate)]));
  }
  assert!(!within_budget(&[(
    fixed,
    Frame {
      next: fixed.next - 1,
      ..fixed
    }
  )]));
}

#[test]
#[ignore = "build historical releases and enforce the Daylight performance budget"]
fn daylight_budget() {
  daylight_budget_daily_frames();
  weather_cases_activate_the_expected_effects();
  let temp = tempfile::tempdir().unwrap();
  let root = temp.path();
  let parent = match Command::new("git")
    .args(["diff", "--quiet", "HEAD", "--", ".."])
    .status()
    .unwrap()
    .code()
  {
    Some(0) => "HEAD^",
    Some(1) if std::env::var_os("GITHUB_ACTIONS").is_none() => "HEAD",
    Some(1) => panic!("CI must benchmark a clean Quickshell checkout"),
    _ => panic!("cannot determine the preceding revision"),
  };
  let previous = Command::new("git")
    .args(["rev-parse", "--verify", parent])
    .output()
    .unwrap();
  assert!(previous.status.success(), "fetch the full Git history");
  let previous = std::str::from_utf8(&previous.stdout).unwrap().trim();
  let target = std::env::current_dir()
    .unwrap()
    .join("target/daylight-budget");
  let candidate = root.join("candidate");
  release(Path::new("."), target.parent().unwrap(), &candidate);
  let mut failures = Vec::new();
  for revision in [FIXED, previous] {
    let reference = root.join(format!("{revision}.bin"));
    if reference.exists() {
      continue;
    }
    let dir = checkout(root, revision);
    assert_eq!(
      timers(&dir),
      timers(Path::new("..")),
      "review idle wakeups vs {revision}"
    );
    release(&dir.join("backend"), &target, &reference);
    println!("Comparing against {revision}");
    if Command::new("cmp")
      .arg("-s")
      .arg(&candidate)
      .arg(&reference)
      .status()
      .unwrap()
      .success()
    {
      println!("Identical release executables");
      continue;
    }
    for source in super::super::SCENES {
      for (w, h) in SIZES {
        let mut cases = weather_cases(source);
        for (case, time) in [
          ("dawn", 1773986400000_i64),
          ("dusk", 1774029600000),
          ("noon", 1782043200000_i64),
          ("night", 1713916800000),
          ("winter", 1713916800000),
        ] {
          let mut request = json!({
            "source":source, "time":time, "latitude":0, "longitude":0,
            "scheduled":true, "preview":false
          });
          if case == "winter" {
            request["seasonDate"] = json!("2026-01-15");
            request["weather"] = json!("moon");
          }
          cases.push((case, request, ""));
        }
        for (case, mut request, previous) in cases {
          request["displays"] = json!([{"name":"TEST","width":w,"height":h}]);
          let scratch = tempfile::tempdir_in(root).unwrap();
          let caches = [scratch.path().join("old"), scratch.path().join("new")];
          let payload = request.to_string();
          let scene = source.strip_prefix("scene:").unwrap_or("alpine");
          let label = format!("{revision} {scene} {w} {case}");
          let mut pairs = vec![];
          for pass in 0..18 {
            if !previous.is_empty() {
              for cache in &caches {
                seed_weather(cache, &request, previous);
              }
            }
            let old = || measure(&reference, &caches[0], &payload);
            let new = || measure(&candidate, &caches[1], &payload);
            let pair = if pass % 2 == 0 {
              (old(), new())
            } else {
              let b = new();
              (old(), b)
            };
            pairs.push(pair);
            if matches!(pass, 5 | 17) {
              print!("{label} n={} ", pairs.len());
              if within_budget(&pairs) {
                break;
              }
              if pass == 17 {
                failures.push(label.clone());
              }
            }
          }
        }
      }
    }
  }
  assert!(
    failures.is_empty(),
    "Daylight budget exceeded: {failures:#?}"
  );
}
