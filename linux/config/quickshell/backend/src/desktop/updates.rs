use super::{available, boolean, command, home, run, Result};
use crate::{atomic, systemd::Manager};
use rustix::fs::{flock, FlockOperation};
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{Read, Seek, SeekFrom},
  path::{Path, PathBuf},
  time::{Duration, Instant},
};

const TIMER: &str = "quickshell-updates.timer";
fn cache() -> Result<PathBuf> {
  Ok(
    env::var_os("XDG_CACHE_HOME")
      .filter(|s| !s.is_empty())
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".cache"))
      .join("system-settings"),
  )
}
fn history(path: &Path) -> Result<Vec<String>> {
  let mut file = fs::File::open(path)?;
  let offset = file.metadata()?.len().saturating_sub(256 * 1024);
  file.seek(SeekFrom::Start(offset))?;
  let mut raw = Vec::new();
  file.take(256 * 1024).read_to_end(&mut raw)?;
  Ok(
    String::from_utf8_lossy(&raw)
      .lines()
      .rev()
      .filter_map(|s| {
        let (date, change) = s.strip_prefix('[')?.split_once("] [ALPM] ")?;
        let (kind, package) = change.split_once(' ')?;
        if package.is_empty()
          || !matches!(kind, "installed" | "removed" | "upgraded" | "downgraded")
        {
          return None;
        }
        Some(format!(
          "{} · {change}",
          date.chars().take(16).collect::<String>().replace('T', " ")
        ))
      })
      .take(30)
      .collect(),
  )
}
fn check(source: &str) -> Result<usize> {
  let dir = cache()?;
  fs::create_dir_all(&dir)?;
  let file = fs::OpenOptions::new()
    .append(true)
    .create(true)
    .open(dir.join(format!("{source}.lock")))?;
  flock(&file, FlockOperation::NonBlockingLockExclusive)
    .map_err(|_| "A check is already running. Refresh in a moment.")?;
  let raw = if source == "aur" {
    run(&["yay", "-Qua", "--color", "never"], 100, &[0])?
  } else {
    run(&["checkupdates"], 100, &[0, 2])?
  };
  let packages = raw.lines().collect::<Vec<_>>();
  let time = gio::glib::DateTime::now_local()?.format("%Y-%m-%d %H:%M")?;
  atomic(
    &dir.join(format!("{source}.json")),
    &json!({"time":time.as_str(),"packages":packages}).to_string(),
  )?;
  Ok(packages.len())
}
fn cached(source: &str) -> Option<Value> {
  let data: Value =
    serde_json::from_slice(&fs::read(cache().ok()?.join(format!("{source}.json"))).ok()?).ok()?;
  (data["time"].is_string() && data["packages"].as_array()?.iter().all(Value::is_string))
    .then_some(data)
}
fn schedule() -> Option<bool> {
  if let Ok(units) = super::unit_files(&[], TIMER) {
    return Some(units.iter().any(|(name, state)| {
      name == TIMER && matches!(state.as_str(), "enabled" | "enabled-runtime")
    }));
  }
  let state = run(
    &["systemctl", "--user", "is-enabled", TIMER],
    10,
    &[0, 1, 4],
  )
  .ok()?;
  Some(matches!(state.as_str(), "enabled" | "enabled-runtime"))
}
pub fn scheduled() -> Result<()> {
  let n = check("check")?;
  if n > 0 {
    let body = format!("{n} packages. Review them in System Settings → Updates.");
    let mut notice = crate::notify::Notice::new("Updates", "Repository updates available");
    notice.body = &body;
    notice.send(10)?;
  }
  Ok(())
}
pub fn handle(action: &str, args: &Value) -> Result<Value> {
  let installed = command(&["pacman", "-Q"])?;
  if matches!(action, "check" | "aur") {
    check(action)?;
  }
  if action == "schedule" {
    let enabled = boolean(args, "enabled")?;
    if enabled && !available("checkupdates") {
      return Err("Daily checks require pacman-contrib.".into());
    }
    let path = home()?
      .join("dotfiles/linux/config/system-settings")
      .join(TIMER);
    if let Ok(manager) = Manager::connect().and_then(Manager::subscribe) {
      if enabled {
        manager.link(&path.with_extension("service").to_string_lossy())?;
        manager.enable(&path.to_string_lossy(), true)?;
      } else {
        manager.enable(TIMER, false)?;
      }
      manager.job(
        if enabled { "start" } else { "stop" },
        TIMER,
        Instant::now() + Duration::from_secs(10),
        None,
      )?;
    } else if enabled {
      command(&[
        "systemctl",
        "--user",
        "link",
        &path.with_extension("service").to_string_lossy(),
      ])?;
      command(&[
        "systemctl",
        "--user",
        "enable",
        "--now",
        &path.to_string_lossy(),
      ])?;
    } else {
      command(&["systemctl", "--user", "disable", "--now", TIMER])?;
    }
  }
  let scheduled = schedule();
  if action == "schedule" && scheduled != args["enabled"].as_bool() {
    return Err("Could not confirm the timer state.".into());
  }
  Ok(
    json!({"installed":installed.lines().collect::<Vec<_>>(),"updates":cached("check"),"aur":cached("aur"),
    "history":history(Path::new("/var/log/pacman.log")).unwrap_or_default(),"scheduled":scheduled,
    "canCheck":available("checkupdates"),"canAur":available("yay"),"terminal":available("kitty"),
    "canUpgrade":(["kitty","sudo","pacman"].into_iter().all(available))}),
  )
}
#[test]
fn history_only_includes_transactions_newest_first() {
  let log = tempfile::NamedTempFile::new().unwrap();
  fs::write(log.path(),"[2026-01-10T08:00:00] [ALPM] upgraded linux (1 -> 2)\n[2026-01-10T08:01:00] [PACMAN] Running arbitrary arguments\n[2026-01-10T08:02:00] [ALPM] removed example (3)\n").unwrap();
  assert_eq!(
    history(log.path()).unwrap(),
    [
      "2026-01-10 08:02 · removed example (3)",
      "2026-01-10 08:00 · upgraded linux (1 -> 2)"
    ]
  );
}
