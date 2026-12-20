//! The guard is a separate session leader. Arm it *before* applying any
//! output changes. Both implementations use the same locks and pending file.
use super::{
  inventory::{self, command, discover},
  layout::*,
  runtime, wayland, Paths, Result,
};
use qs_backend::atomic;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{
    flock,
    inotify::{self, CreateFlags, WatchFlags},
    FlockOperation,
  },
  process::{getuid, setsid},
  time::{clock_gettime, ClockId},
};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
  env,
  ffi::OsString,
  fmt::Write as _,
  fs::{self, File, OpenOptions},
  io::{self, Read, Write},
  os::unix::fs::symlink,
  path::{Path, PathBuf},
  process::{Command, Stdio},
  thread,
  time::Duration,
};

fn config() -> Result<PathBuf> {
  Ok(
    env::var_os("XDG_CONFIG_HOME")
      .map(PathBuf::from)
      .unwrap_or(crate::settings::home()?.join(".config")),
  )
}
fn hooks() -> Result<PathBuf> {
  Ok(crate::settings::home()?.join("dotfiles/linux/config/autorandr"))
}
fn write(path: &Path, value: &impl Serialize) -> Result<()> {
  Ok(atomic(
    path,
    &(serde_json::to_string_pretty(value)? + "\n"),
  )?)
}
fn now(clock: ClockId) -> f64 {
  let t = clock_gettime(clock);
  t.tv_sec as f64 + t.tv_nsec as f64 / 1e9
}
fn remaining(p: &Value) -> Result<f64> {
  Ok(
    p["monotonicDeadline"]
      .as_f64()
      .ok_or("Missing trial deadline")?
      - now(ClockId::Monotonic),
  )
}
impl Paths {
  pub(super) fn lock(&self, store: bool) -> Result<File> {
    let path = if store {
      runtime().join(format!("dotfiles-monitor-store-{}.lock", getuid().as_raw()))
    } else {
      self.dir.join("operation.lock")
    };
    let lock = OpenOptions::new().create(true).append(true).open(path)?;
    flock(&lock, FlockOperation::LockExclusive)?;
    Ok(lock)
  }
  pub(super) fn read(&self, key: &str) -> Result<Value> {
    match fs::read(self.dir.join(key)) {
      Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Value::Null),
      bytes => Ok(serde_json::from_slice(&bytes?)?),
    }
  }
  pub(super) fn write(&self, key: &str, value: &impl Serialize) -> Result<()> {
    write(&self.dir.join(key), value)
  }
  pub(super) fn remove(&self, key: &str) -> Result<()> {
    match fs::remove_file(self.dir.join(key)) {
      Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
      r => Ok(r?),
    }
  }
  pub(super) fn load(&self) -> Result<Store> {
    let store: Store = serde_json::from_slice(&fs::read(&self.store)?)?;
    store.validate()?;
    Ok(store)
  }
  fn edit(&self, op: &str, value: &str, extra: &str) -> Result<()> {
    let _lock = self.lock(true)?;
    let mut store = self.load()?;
    let profiles = &mut store.profiles;
    match op {
      "save" => {
        let p: Profile = serde_json::from_str(value)?;
        if p.name != extra && profiles.iter().any(|old| p.name == old.name) {
          return Err("A profile with that name already exists".into());
        }
        if p.preferred {
          let key = topology(&p.outputs);
          for other in profiles.iter_mut() {
            if other.session == p.session && topology(&other.outputs) == key {
              other.preferred = false;
            }
          }
        }
        profiles.retain(|p| p.name != extra);
        profiles.push(p);
      }
      "automatic" => store.automatic = serde_json::from_str(value)?,
      "delete" => profiles.retain(|p| p.name != value),
      "rename" => {
        if profiles.iter().any(|p| p.name == extra) {
          return Err("A profile with that name already exists".into());
        }
        profiles
          .iter_mut()
          .find(|p| p.name == value)
          .ok_or("Profile no longer exists")?
          .name = extra.into();
      }
      "import" => {
        for p in inventory::import(&config()?.join("autorandr"))? {
          if !profiles.iter().any(|old| old.name == p.name) {
            profiles.push(p);
          }
        }
      }
      _ => return Err("Invalid profile action".into()),
    }
    store.validate()?;
    write(&self.store, &store)?;
    if op == "automatic" {
      self.remove("hold")?;
    }
    Ok(())
  }
  pub(super) fn snapshot(&self) -> Result<Value> {
    let store = self.load()?;
    let outputs = discover()?;
    let mut profiles = Vec::new();
    for p in &store.profiles {
      let mut item = serde_json::to_value(p)?;
      let resolved = if p.session == session() {
        resolve(&p.outputs, &outputs, true)
      } else {
        Err("Different desktop session".into())
      };
      item["available"] = json!(resolved.is_ok());
      item["current"] = json!(resolved
        .as_ref()
        .is_ok_and(|layout| equal(layout, &outputs)));
      item["reason"] = json!(resolved.err().map(|e| e.to_string()).unwrap_or_default());
      profiles.push(item);
    }
    let error = self.read("automation-error")?;
    Ok(
      json!({"session":session(),"automatic":store.automatic,"outputs":outputs,"profiles":profiles,
      "pending":self.read("pending")?,"automationError":error.as_str().unwrap_or_default()}),
    )
  }
  pub(super) fn block(&self) -> Result<()> {
    if wayland() {
      return Ok(());
    }
    let target = config()?.join("autorandr/block");
    let source = hooks()?.join("block");
    fs::create_dir_all(target.parent().unwrap())?;
    if !target.try_exists()? && !target.is_symlink() {
      symlink(&source, &target)?;
    }
    if target.canonicalize()? != source.canonicalize()? {
      return Err(
        "Existing autorandr block hook needs integration with the dotfiles monitor block hook"
          .into(),
      );
    }
    Ok(())
  }
  pub(super) fn postswitch(
    &self,
    reason: &str,
    name: &str,
    outputs: Option<&[Output]>,
  ) -> Result<()> {
    if wayland() {
      return Ok(());
    }
    let count = outputs
      .map(|rows| rows.iter().filter(|o| o.enabled).count().to_string())
      .unwrap_or_default();
    if let Err(e) = command(
      Command::new(hooks()?.join("postswitch"))
        .env("AUTORANDR_CURRENT_PROFILE", name)
        .env("DOTFILES_MONITOR_SWITCH", reason)
        .env("DOTFILES_MONITOR_DISPLAY_COUNT", count),
    ) {
      self.write(
        "automation-error",
        &format!("Layout applied; postswitch hook failed: {e}"),
      )?;
    }
    Ok(())
  }
  pub(super) fn apply(&self, outputs: &[Output]) -> Result<()> {
    validate(outputs)?;
    if wayland() {
      let mut rules = Vec::new();
      for o in outputs
        .iter()
        .filter(|o| o.enabled)
        .chain(outputs.iter().filter(|o| !o.enabled))
      {
        let mut rule = format!("hl.monitor({{output = \"{}\"", o.connector);
        if o.enabled {
          write!(
            rule,
            ", mode = \"{}@{}\", position = \"{}x{}\", scale = {}, transform = {}",
            o.mode,
            o.rate,
            o.x,
            o.y,
            o.scale,
            o.transform()?
          )?;
          if let Some(depth) = o.depth {
            write!(rule, ", bitdepth = {depth}")?;
          }
        } else {
          rule.push_str(", disabled = true");
        }
        rule.push_str("})");
        rules.push(rule);
      }
      let response = command(Command::new("hyprctl").args(["eval", &rules.join("; ")]))?;
      if response.trim().is_empty()
        || response
          .lines()
          .map(str::trim)
          .any(|line| !line.is_empty() && line != "ok")
      {
        return Err(
          format!(
            "Hyprland rejected the monitor configuration: {}",
            response.trim()
          )
          .into(),
        );
      }
    } else {
      let native = self.dir.join("native");
      let dir = native.join("autorandr/trial");
      let mut config = String::new();
      let mut setup = String::new();
      for o in outputs {
        if let Some(id) = o.identity.strip_prefix("edid:") {
          writeln!(setup, "{} {id}", o.connector)?;
        }
        writeln!(config, "output {}", o.connector)?;
        if !o.enabled {
          config.push_str("off\n");
          continue;
        }
        let f = 1. / o.scale;
        writeln!(
          config,
          "mode {}\npos {}x{}\nrate {}\nrotate {}\ntransform {f:.6},0,0,0,{f:.6},0,0,0,1",
          o.mode, o.x, o.y, o.rate, o.rotation
        )?;
        if o.primary {
          config.push_str("primary\n");
        }
      }
      atomic(&dir.join("config"), &config)?;
      atomic(&dir.join("setup"), &setup)?;
      command(
        Command::new("autorandr")
          .args([
            "--load",
            "trial",
            "--force",
            "--skip-options",
            "gamma,brightness",
          ])
          .env("XDG_CONFIG_HOME", native),
      )?;
    }
    Ok(())
  }
  pub(super) fn restore(&self, p: &Value) -> Result<()> {
    let outputs = discover()?;
    let before: Vec<Output> = serde_json::from_value(p["before"].clone())?;
    if !outputs.is_empty()
      && resolve(&before, &outputs, false)
        .and_then(|draft| self.apply(&draft))
        .is_err()
    {
      // A dock or mode disappeared. Recover one connected panel first.
      let mut fallback = clean(&outputs);
      for (i, o) in fallback.iter_mut().enumerate() {
        o.reset(&outputs[i]);
        o.enabled = i == 0;
        o.primary = i == 0;
        if o.depth.is_some() {
          o.depth = Some(8);
        }
      }
      self.apply(&fallback)?;
    }
    self.write("hold", &topology(&clean(&outputs)))?;
    self.remove("pending")
  }
  fn arm(&self, token: &str) -> Result<()> {
    let mut child = Command::new(env::current_exe()?)
      .args(["monitors", "guard", token])
      .stdin(Stdio::null())
      .stdout(Stdio::piped())
      .stderr(Stdio::null())
      .spawn()?;
    let mut pipe = child.stdout.take().unwrap();
    let timeout = Duration::from_secs(2).try_into()?;
    let mut byte = [0];
    if poll(&mut [PollFd::new(&pipe, PollFlags::IN)], Some(&timeout))? > 0
      && pipe.read(&mut byte)? == 1
      && byte == [1]
      && child.try_wait()?.is_none()
    {
      return Ok(());
    }
    Err("Display rollback guard did not become ready".into())
  }
  fn trial(&self, value: &str) -> Result<Value> {
    let _lock = self.lock(false)?;
    if !self.read("pending")?.is_null() {
      return Err("Confirm or revert the current monitor change first".into());
    }
    let requested: Vec<Output> = serde_json::from_str(value)?;
    validate(&requested)?;
    let connected = discover()?;
    let draft = resolve(&requested, &connected, true)?;
    let before = clean(&connected);
    self.block()?;
    self.managed()?;
    self.stop_kanshi()?;
    let token = format!("{:032x}", fastrand::u128(..));
    let pending = json!({"token":token,"deadline":now(ClockId::Realtime)+20.,"monotonicDeadline":now(ClockId::Monotonic)+20.,
      "before":before,"after":draft,"topology":topology(&before)});
    self.write("pending", &pending)?;
    if let Err(e) = self.arm(&token).and_then(|_| self.apply(&draft)) {
      self.restore(&pending)?;
      return Err(e);
    }
    Ok(pending)
  }
  fn confirm(&self, token: &str, keep: bool) -> Result<Option<Vec<Output>>> {
    let _lock = self.lock(false)?;
    let p = self.read("pending")?;
    if p["token"] != token {
      return Err("This display trial has already ended".into());
    }
    if !keep {
      self.restore(&p)?;
      return Ok(None);
    }
    let current = discover()?;
    let outputs = clean(&current);
    if remaining(&p)? <= 0. || json!(topology(&outputs)) != p["topology"] {
      self.restore(&p)?;
      return Err(
        "Trial expired or connected displays changed; restored the previous layout".into(),
      );
    }
    let after: Vec<Output> = serde_json::from_value(p["after"].clone())?;
    if !equal(&after, &current)
      || after.iter().any(|o| {
        !outputs
          .iter()
          .any(|a| a.connector == o.connector && a.identity == o.identity)
      })
    {
      self.restore(&p)?;
      return Err(
        "The applied layout did not match the draft; restored the previous layout".into(),
      );
    }
    self.write("hold", &p["topology"])?;
    self.remove("pending")?;
    Ok(Some(outputs))
  }
  fn guard(&self, token: &str) -> Result<()> {
    setsid()?;
    let fd = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
    // Only atomic replacement and deletion: CLOSE_WRITE would wake us on
    // every release of our own operation.lock.
    inotify::add_watch(&fd, &self.dir, WatchFlags::DELETE | WatchFlags::MOVED_TO)?;
    self.write("guard-ready", &token)?;
    io::stdout().write_all(&[1])?;
    io::stdout().flush()?;
    loop {
      let lock = self.lock(false)?;
      let pending = self.read("pending")?;
      if pending["token"] != token {
        return Ok(());
      }
      let seconds = remaining(&pending)?;
      if seconds <= 0. {
        match self.restore(&pending) {
          Ok(()) => return Ok(()),
          Err(e) => {
            let _ = self.write("automation-error", &format!("Rollback retry: {e}"));
          }
        }
        drop(lock);
        thread::sleep(Duration::from_millis(500));
        continue;
      }
      drop(lock);
      let timeout = Duration::from_secs_f64(seconds.min(20.)).try_into()?;
      if poll(&mut [PollFd::new(&fd, PollFlags::IN)], Some(&timeout))? > 0 {
        let mut buffer = [0u8; 4096];
        rustix::io::read(&fd, &mut buffer[..])?;
      }
    }
  }
}
pub fn run(args: &[OsString]) -> Result<()> {
  let args = args
    .iter()
    .map(|s| s.to_str().ok_or("Invalid display argument"))
    .collect::<std::result::Result<Vec<_>, _>>()?;
  let op = *args.first().ok_or("Missing display operation")?;
  let value = args.get(1).copied().unwrap_or_default();
  let extra = args.get(2).copied().unwrap_or_default();
  let paths = Paths::new()?;
  match op {
    "snapshot" => println!("{}", paths.snapshot()?),
    "details" => println!("{}", inventory::details(value)?),
    "validate" => {
      paths.load()?;
    }
    "import-autorandr" => println!(
      "{}",
      serde_json::to_string_pretty(&inventory::import(Path::new(value))?)?
    ),
    "apply" => println!("{}", paths.trial(value)?),
    "keep" | "revert" => {
      let outputs = paths.confirm(value, op == "keep")?;
      paths.postswitch(op, "", outputs.as_deref())?;
    }
    "guard" => paths.guard(value)?,
    "profile-color" => {
      if let Err(e) = paths.color(value) {
        paths.write(
          "automation-error",
          &format!("Could not restore profile color depth: {e}"),
        )?;
        return Err(e);
      }
    }
    _ => paths.edit(op, value, extra)?,
  }
  Ok(())
}
