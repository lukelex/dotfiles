//! Release-only comparisons. Always build the pinned revision from Git.
use super::{measure, Frame};
use serde_json::json;
use std::{
  fs,
  path::{Path, PathBuf},
  process::{Command, Stdio},
};

const FIXED: &str = "c812e664f5d8f8e9c5ca2abc34ba3b4489938341";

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
    let caches = [dir.join("old-cache"), dir.join("new-cache")];
    for source in super::super::SCENES {
      for (w, h) in [(1920, 1080), (3840, 2160), (5120, 1440)] {
        for (case, time) in [
          ("noon", 1782043200000_i64),
          ("night", 1713916800000),
          ("winter", 1713916800000),
        ] {
          let mut request = json!({
            "source":source, "time":time, "latitude":0, "longitude":0,
            "scheduled":true, "preview":false, "displays":[{"name":"TEST","width":w,"height":h}]
          });
          if case == "winter" {
            request["seasonDate"] = json!("2026-01-15");
            request["weather"] = json!("moon");
          }
          let request = request.to_string();
          let scene = source.strip_prefix("scene:").unwrap_or("alpine");
          let label = format!("{revision} {scene} {w} {case}");
          let mut pairs = vec![];
          for pass in 0..18 {
            let old = || measure(&reference, &caches[0], &request);
            let new = || measure(&candidate, &caches[1], &request);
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
