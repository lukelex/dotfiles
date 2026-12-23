//! Standalone, independent of the graphical session and its restart policy.
#[path = "../network/diagnostics.rs"]
mod diagnostics;
#[path = "../network/probes.rs"]
mod probes;
use chrono::{DateTime, NaiveDate, SecondsFormat, Utc};
use rustix::fs::{flock, FlockOperation, Mode};
use serde_json::{json, Value};
use std::{
  env,
  fs::{self, File, OpenOptions},
  io::{self, Write},
  path::PathBuf,
  process::Command,
  thread,
  time::{Duration, Instant, SystemTime},
};

struct Log {
  path: PathBuf,
  day: NaiveDate,
  file: File,
}

fn now() -> DateTime<Utc> {
  SystemTime::now().into()
}

impl Log {
  fn open(path: PathBuf) -> io::Result<Self> {
    let file = OpenOptions::new().append(true).create(true).open(&path)?;
    let modified: DateTime<Utc> = file.metadata()?.modified()?.into();
    Ok(Self {
      path,
      day: modified.date_naive(),
      file,
    })
  }

  fn rotate(&mut self, day: NaiveDate) -> io::Result<()> {
    if day <= self.day {
      return Ok(());
    }
    fs::rename(
      &self.path,
      self.path.with_extension(format!("jsonl.{}", self.day)),
    )?;
    self.file = OpenOptions::new()
      .append(true)
      .create(true)
      .open(&self.path)?;
    self.day = day;
    let mut backups = Vec::new();
    for entry in fs::read_dir(self.path.parent().unwrap())? {
      let entry = entry?;
      let name = entry.file_name();
      if name
        .to_str()
        .and_then(|n| n.strip_prefix("monitor.jsonl."))
        .is_some_and(|s| s.len() == 10 && s.parse::<NaiveDate>().is_ok())
      {
        backups.push(entry.path());
      }
    }
    backups.sort_unstable();
    for path in backups.iter().rev().skip(7) {
      fs::remove_file(path)?;
    }
    Ok(())
  }

  fn record(&mut self, kind: &str, mut fields: Value) -> io::Result<()> {
    let time = now();
    self.rotate(time.date_naive())?;
    fields["time"] = json!(time.to_rfc3339_opts(SecondsFormat::Micros, false));
    fields["kind"] = json!(kind);
    let mut line = serde_json::to_vec(&fields)?;
    line.push(b'\n');
    self.file.write_all(&line)
  }
}

fn command(args: &[&str]) -> Value {
  command_since(args, Instant::now())
}

fn command_since(args: &[&str], start: Instant) -> Value {
  match qs_backend::query::run_until(
    Command::new(args[0]).args(&args[1..]),
    start + Duration::from_secs(3),
    None,
  ) {
    Ok(mut out) => {
      out.stdout.extend(out.stderr);
      let text: String = String::from_utf8_lossy(&out.stdout)
        .trim()
        .chars()
        .take(24000)
        .collect();
      json!({"ok":out.status.success(),"exit_code":out.status.code(),"ms":start.elapsed().as_millis(),"output":text})
    }
    Err(e) => probes::result(start, Err(e)),
  }
}

fn snapshot(interface: Option<&str>) -> Value {
  let mut jobs: Vec<(&str, &[&str])> = vec![
    ("addresses", &["ip", "-brief", "address"]),
    ("routes", &["ip", "route", "show", "table", "all"]),
    ("neighbours", &["ip", "neigh"]),
    (
      "networkmanager",
      &[
        "journalctl",
        "-b",
        "-u",
        "NetworkManager",
        "--since",
        "2 minutes ago",
        "-n",
        "150",
        "--no-pager",
      ],
    ),
    (
      "kernel",
      &[
        "journalctl",
        "-b",
        "-k",
        "--since",
        "2 minutes ago",
        "-n",
        "100",
        "--no-pager",
      ],
    ),
    ("dns_config", &["cat", "/etc/resolv.conf"]),
  ];
  let device;
  let link;
  if let Some(dev) = interface {
    device = ["nmcli", "device", "show", dev];
    link = ["ip", "-s", "link", "show", "dev", dev];
    jobs.extend([("device", &device[..]), ("link", &link[..])]);
  }
  let links = &diagnostics::Links::default();
  thread::scope(|s| {
    let workers: Vec<_> = jobs
      .into_iter()
      .map(|(key, args)| {
        (
          key,
          s.spawn(move || {
            let start = Instant::now();
            match diagnostics::read(key, interface, links) {
              Some(text) => probes::result(start, Ok(text.chars().take(24000).collect())),
              None => command_since(args, start),
            }
          }),
        )
      })
      .collect();
    workers
      .into_iter()
      .map(|(key, t)| (key.to_owned(), t.join().unwrap()))
      .collect()
  })
}

fn state(sample: &Value) -> Value {
  let mut state = json!({"interface":sample["interface"],"gateway_address":sample["gateway"],"carrier":sample["link"]["carrier"]});
  for (name, p) in sample["probes"].as_object().unwrap() {
    state[name] = p["ok"].clone()
  }
  state
}

#[derive(Default)]
struct Cooldown {
  pending: bool,
  last: Option<Instant>,
}
impl Cooldown {
  fn take(&mut self, changed: bool, now: Instant) -> bool {
    self.pending |= changed;
    if !self.pending
      || self
        .last
        .is_some_and(|last| now.duration_since(last).as_secs() < 60)
    {
      return false;
    }
    self.pending = false;
    self.last = Some(now);
    true
  }
}

fn main() -> io::Result<()> {
  let mut once = false;
  let mut targets = Vec::new();
  let mut dir = env::var_os("XDG_STATE_HOME")
    .map(PathBuf::from)
    .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(".local/state"))
    .join("network-monitor");
  let mut args = env::args().skip(1);
  while let Some(arg) = args.next() {
    match arg.as_str() {
      "--once" => once = true,
      "--state-dir" => {
        dir = args
          .next()
          .ok_or_else(|| io::Error::other("Missing state path"))?
          .into()
      }
      "--https-target" => {
        let url = args
          .next()
          .ok_or_else(|| io::Error::other("Missing target"))?;
        let host = url
          .strip_prefix("https://")
          .and_then(|s| s.split('/').next());
        if !host.is_some_and(|h| !h.is_empty() && !h.contains('@')) {
          return Err(io::Error::other("Expected public HTTPS URL"));
        }
        if !targets.contains(&url) {
          targets.push(url)
        }
      }
      _ => {
        return Err(io::Error::other(
          "Expected --once, --state-dir DIR or --https-target URL",
        ))
      }
    }
  }
  rustix::process::umask(Mode::from_raw_mode(0o077));
  fs::create_dir_all(&dir)?;
  let lock = OpenOptions::new()
    .append(true)
    .create(true)
    .open(dir.join("lock"))?;
  flock(&lock, FlockOperation::NonBlockingLockExclusive)
    .map_err(|_| io::Error::other("Cannot acquire network monitor lock"))?;
  let mut log = Log::open(dir.join("monitor.jsonl"))?;
  curl::init();
  let mut workers = probes::Workers::new();
  let mut https = probes::Https::new();
  let mut previous = Value::Null;
  let mut previous_targets = Value::Null;
  let mut next_targets = Instant::now();
  let mut snapshots = Cooldown::default();
  loop {
    let start = Instant::now();
    let sample = probes::sample(&mut workers, &mut https);
    let mut current = state(&sample);
    let interface = sample["interface"].as_str().map(str::to_owned);
    log.record("sample", sample)?;
    let mut changed = current != previous;
    if changed {
      log.record("transition", json!({"before":previous,"after":current}))?;
      previous = current.clone();
      current["time"] = json!(now().to_rfc3339_opts(SecondsFormat::Micros, false));
      println!("{current}");
    }
    if !targets.is_empty() && start >= next_targets {
      let mut data = json!({});
      let mut status = json!({});
      for chunk in targets.chunks(8) {
        for (url, probe) in chunk.iter().zip(https.batch(chunk, false)) {
          status[url] = probe["ok"].clone();
          data[url] = probe;
        }
      }
      log.record("target_sample", json!({"probes":data}))?;
      if status != previous_targets {
        log.record(
          "target_transition",
          json!({"before":previous_targets,"after":status}),
        )?;
        println!("{}", json!({"targets":data}));
        previous_targets = status;
        changed = true;
      }
      next_targets = start + Duration::from_secs(30);
    }
    if snapshots.take(changed, start) {
      let mut fields = json!({});
      fields["diagnostics"] = snapshot(interface.as_deref());
      log.record("snapshot", fields)?;
      // Release free pages after the concurrent diagnostics and TLS handshake.
      // SAFETY: glibc's malloc_trim is thread-safe and takes no pointers.
      #[cfg(target_env = "gnu")]
      unsafe {
        libc::malloc_trim(0);
      }
    }
    if once {
      return Ok(());
    }
    thread::sleep(Duration::from_secs(5).saturating_sub(start.elapsed()));
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn flapping_is_coalesced_without_losing_the_last_transition() {
    let mut gate = Cooldown::default();
    let t = Instant::now();
    assert!(gate.take(true, t));
    assert!(!gate.take(true, t + Duration::from_secs(1)));
    assert!(!gate.take(false, t + Duration::from_secs(59)));
    assert!(gate.take(false, t + Duration::from_secs(60)));
    assert!(!gate.take(false, t + Duration::from_secs(120)));
  }
  #[test]
  fn rotation_keeps_seven_utc_days_and_unrelated_files() {
    let tmp = tempfile::tempdir().unwrap();
    let mut log = Log::open(tmp.path().join("monitor.jsonl")).unwrap();
    File::create(tmp.path().join("monitor.jsonl.save")).unwrap();
    let day = log.day;
    for n in 1..=9 {
      log.rotate(day + chrono::Days::new(n)).unwrap()
    }
    assert_eq!(tmp.path().read_dir().unwrap().count(), 9);
    assert!(tmp.path().join("monitor.jsonl.save").exists());
    assert!(!tmp.path().join(format!("monitor.jsonl.{day}")).exists());
  }
}
