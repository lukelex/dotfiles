//! Read-only Linux cgroup v2 sample. No command lines or environment values.
use std::{
  collections::BTreeMap,
  fs, io,
  path::{Path, PathBuf},
  process::Command,
  time::{Duration, Instant},
};

fn field(text: &str, key: &str) -> Option<u64> {
  text.lines().find_map(|line| {
    let mut words = line.split_whitespace();
    (words.next()? == key).then(|| words.next()?.parse().ok())?
  })
}

#[derive(Default)]
struct Sample {
  cpu: u64,
  anon: u64,
  threads: BTreeMap<(String, String), (u64, u64)>,
}

fn tasks(dir: &Path, sample: &mut Sample) -> io::Result<()> {
  for entry in fs::read_dir(dir)? {
    let entry = entry?;
    if entry.file_type()?.is_dir() {
      tasks(&entry.path(), sample)?;
    }
  }
  for pid in fs::read_to_string(dir.join("cgroup.procs"))?.lines() {
    let root = PathBuf::from("/proc").join(pid);
    let Ok(name) = fs::read_to_string(root.join("comm")) else {
      continue;
    };
    let Ok(threads) = fs::read_dir(root.join("task")) else {
      continue;
    };
    for task in threads.flatten() {
      let read = |file| fs::read_to_string(task.path().join(file));
      let (Ok(stat), Ok(status)) = (read("schedstat"), read("status")) else {
        continue;
      };
      let Some(ns) = stat.split_whitespace().next().and_then(|v| v.parse().ok()) else {
        continue;
      };
      let Some(switches) = field(&status, "voluntary_ctxt_switches:") else {
        continue;
      };
      let key = (
        format!("{}:{pid}", name.trim()),
        task.file_name().to_string_lossy().into_owned(),
      );
      sample.threads.insert(key, (ns, switches));
    }
  }
  Ok(())
}

fn sample(dir: &Path) -> io::Result<Sample> {
  let mut s = Sample::default();
  for (file, key, value) in [
    ("cpu.stat", "usage_usec", &mut s.cpu),
    ("memory.stat", "anon", &mut s.anon),
  ] {
    *value =
      field(&fs::read_to_string(dir.join(file))?, key).ok_or_else(|| io::Error::other(key))?;
  }
  tasks(dir, &mut s)?;
  Ok(s)
}

fn deltas(a: &Sample, b: &Sample) -> BTreeMap<String, (u64, u64)> {
  let mut rows = BTreeMap::new();
  for (key, &(ns, switches)) in &b.threads {
    if let Some(&(start, count)) = a.threads.get(key) {
      let row = rows.entry(key.0.clone()).or_insert((0, 0));
      row.0 += ns.saturating_sub(start);
      row.1 += switches.saturating_sub(count);
    }
  }
  rows
}

fn main() -> io::Result<()> {
  let seconds = std::env::args().nth(1).unwrap_or_else(|| "30".into());
  let seconds = seconds
    .parse::<u64>()
    .ok()
    .filter(|v| (1..=3600).contains(v))
    .ok_or_else(|| io::Error::other("expected 1..3600 seconds"))?;
  let output = Command::new("systemctl")
    .args([
      "--user",
      "show",
      "-p",
      "ControlGroup",
      "--value",
      "quickshell.service",
      "kmonad-device-manager.service",
      "dotfiles-idle.service",
      "gammastep.service",
      "network-monitor.service",
      "bluetooth-notify.service",
      "usb-notify.service",
    ])
    .output()?;
  let mut groups = Vec::new();
  for path in String::from_utf8_lossy(&output.stdout)
    .lines()
    .filter(|s| s.ends_with(".service"))
  {
    let dir = Path::new("/sys/fs/cgroup").join(path.trim_start_matches('/'));
    groups.push((dir.clone(), sample(&dir)?, Instant::now()));
  }
  if groups.is_empty() {
    return Err(io::Error::other(
      "no running services found; check systemctl --user",
    ));
  }
  std::thread::sleep(Duration::from_secs(seconds));
  println!(
    "{:<36} {:>9} {:>10} {:>10}",
    "unit / process", "CPU %", "anon MiB", "vol CS/s"
  );
  for (dir, a, start) in groups {
    let name = dir.file_name().unwrap().to_string_lossy();
    let Ok(b) = sample(&dir) else {
      eprintln!("{name}: stopped");
      continue;
    };
    let elapsed = start.elapsed().as_secs_f64();
    let Some(cpu) = b.cpu.checked_sub(a.cpu) else {
      eprintln!("{name}: counters reset");
      continue;
    };
    println!(
      "{name:<36} {:9.3} {:10.2}",
      cpu as f64 / elapsed / 1e4,
      b.anon as f64 / 1048576.
    );
    for (proc, (ns, switches)) in deltas(&a, &b) {
      println!(
        "  {proc:<34} {:9.3} {:>10} {:10.2}",
        ns as f64 / elapsed / 1e7,
        "-",
        switches as f64 / elapsed
      );
    }
  }
  Ok(())
}

#[test]
fn counts_only_matching_threads_and_voluntary_switches() {
  assert_eq!(
    field(
      "nonvoluntary_ctxt_switches: 42\nvoluntary_ctxt_switches: 3",
      "voluntary_ctxt_switches:"
    ),
    Some(3)
  );
  let mut a = Sample::default();
  let mut b = Sample::default();
  for (tid, before, after) in [("1", 3, 7), ("2", 10, 12)] {
    let key = ("engine".to_string(), tid.to_string());
    a.threads.insert(key.clone(), (before, before));
    b.threads.insert(key, (after, after));
  }
  b.threads.insert(("new".into(), "3".into()), (20, 30));
  assert_eq!(deltas(&a, &b), BTreeMap::from([("engine".into(), (6, 6))]));
}
