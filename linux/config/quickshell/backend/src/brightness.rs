//! DDC and laptop brightness. Every hardware call is bounded; the lock
//! sidecar waits on the supervisor's pipe, never a recycled process ID.
use qs_backend::query;
use rustix::event::{poll, PollFd, PollFlags};
use rustix::fs::{flock, FlockOperation};
use std::{
  env,
  ffi::OsString,
  fs, io,
  io::{BufRead, BufReader},
  os::unix::net::UnixStream,
  path::PathBuf,
  process::Command,
  time::{Duration, Instant},
};

fn output(cmd: &mut Command) -> Option<String> {
  let result = query::run(cmd, 1, None).ok()?;
  result
    .status
    .success()
    .then(|| String::from_utf8_lossy(&result.stdout).trim().to_owned())
}

pub(crate) fn buses(text: &str) -> Vec<u32> {
  let mut valid = false;
  let mut result = Vec::new();
  for line in text.lines().map(str::trim) {
    if line.starts_with("Display ") {
      valid = true;
    } else if line.starts_with("Invalid display") {
      valid = false;
    } else if let Some(path) = line.strip_prefix("I2C bus:").filter(|_| valid) {
      if let Some(bus) = path
        .trim()
        .strip_prefix("/dev/i2c-")
        .and_then(|n| n.parse().ok())
      {
        if !result.contains(&bus) {
          result.push(bus)
        }
      }
    }
  }
  result
}
pub(crate) fn ddc_value(text: &str) -> Option<u32> {
  let (_, number) = text
    .split_once("current")?
    .1
    .trim_start()
    .strip_prefix("value")?
    .split_once('=')?;
  number
    .split(',')
    .next()?
    .trim()
    .parse()
    .ok()
    .filter(|v| *v <= 100)
}
mod native;
mod worker;
use native::{Level, Reply};
pub(crate) use worker::Session;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Device {
  Panel(String),
  Ddc(u32, String),
}

// An explicit PATH wrapper takes precedence over hardware access. This also
// keeps isolated helper/lock fixtures independent of the host's devices.
fn overridden(name: &str) -> bool {
  let Some(path) = env::var_os("PATH") else {
    return true;
  };
  for dir in env::split_paths(&path) {
    if dir.join(name).is_file() {
      return !matches!(dir.to_str(), Some("/usr/bin" | "/bin"));
    }
  }
  !env::split_paths(&path).any(|p| p == std::path::Path::new("/usr/bin"))
}

#[derive(Clone, Copy)]
pub(crate) struct Calls<'a> {
  end: Instant,
  stop: Option<&'a UnixStream>,
  session: Option<&'a worker::Session>,
}
impl Calls<'_> {
  pub fn seconds(seconds: u64) -> Self {
    Self {
      end: Instant::now() + Duration::from_secs(seconds),
      stop: None,
      session: None,
    }
  }
  fn call(&self, cmd: &mut Command) -> io::Result<std::process::Output> {
    query::run_until(cmd, self.end, self.stop)
  }
  fn worker(&self, request: native::Request) -> io::Result<Reply> {
    if let Some(session) = self.session {
      match session.request(self, &request)? {
        Reply::Uncached => (),
        reply => return Ok(reply),
      }
    }
    let out = self.call(Command::new("/proc/self/exe").args([
      "brightness",
      "--native",
      &serde_json::to_string(&request)?,
    ]))?;
    if !out.status.success() {
      return Err(io::Error::other("Brightness worker failed"));
    }
    Ok(serde_json::from_slice(&out.stdout)?)
  }
  pub fn panel(&self) -> io::Result<Device> {
    if !overridden("light") && !overridden("ddcutil") {
      if let Reply::Devices(mut devices) = self.worker(native::Request::Discover(true))? {
        if let Some(device) = devices.pop() {
          return Ok(device);
        }
      }
    }
    Ok(Device::Panel(String::new()))
  }
  pub fn monitors(&self) -> io::Result<Vec<Device>> {
    if !overridden("ddcutil") && !overridden("light") {
      if let Reply::Devices(devices) = self.worker(native::Request::Discover(false))? {
        return Ok(devices);
      }
    }
    let out = match self.call(Command::new("ddcutil").arg("detect")) {
      Ok(out) => out.stdout,
      Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
      Err(e) => return Err(e),
    };
    let identity = format!("cli:{:x}", <sha2::Sha256 as sha2::Digest>::digest(&out));
    Ok(
      buses(&String::from_utf8_lossy(&out))
        .into_iter()
        .map(|bus| Device::Ddc(bus, identity.clone()))
        .collect(),
    )
  }
  fn access(&self, device: &Device, set: Option<Level>) -> io::Result<Level> {
    let native = match device {
      Device::Panel(id) => !id.is_empty(),
      Device::Ddc(_, id) => !id.starts_with("cli:"),
    };
    if native {
      match self.worker(native::Request::Access(device.clone(), set))? {
        Reply::Value(level) if level.max > 0 && level.value <= level.max => return Ok(level),
        Reply::Unsupported => (), // verified device, e.g. light has extra permissions
        Reply::WriteFailed => return Err(io::Error::other("Brightness write failed")),
        _ => {
          return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "Brightness displays changed",
          ))
        }
      }
    }
    let mut cmd = match device {
      Device::Panel(_) => {
        let mut cmd = Command::new("light");
        cmd.arg(if set.is_some() { "-S" } else { "-G" });
        cmd
      }
      Device::Ddc(bus, _) => {
        let mut cmd = Command::new("ddcutil");
        cmd
          .arg(format!("--bus={bus}"))
          .args([if set.is_some() { "setvcp" } else { "getvcp" }, "10"]);
        cmd
      }
    };
    if let Some(n) = set {
      cmd.arg(
        match device {
          Device::Panel(_) => n.percentage(),
          Device::Ddc(..) => n.value,
        }
        .to_string(),
      );
    }
    let out = self.call(&mut cmd)?;
    if !out.status.success() {
      return Err(io::Error::other("Brightness command failed"));
    }
    if let Some(n) = set {
      return Ok(n);
    }
    let text = String::from_utf8_lossy(&out.stdout);
    match device {
      Device::Panel(_) => text
        .trim()
        .parse::<f64>()
        .ok()
        .filter(|v| (0.0..=100.0).contains(v))
        .map(|v| v.round() as u32),
      Device::Ddc(..) => ddc_value(&text),
    }
    .map(Level::percent)
    .ok_or_else(|| io::Error::other("Brightness unavailable"))
  }
  pub fn get(&self, device: &Device) -> io::Result<u32> {
    self.access(device, None).map(Level::percentage)
  }
  pub fn set(&self, device: &Device, value: u32) -> io::Result<()> {
    if value > 100 {
      return Err(io::ErrorKind::InvalidInput.into());
    }
    self.access(device, Some(Level::percent(value))).map(drop)
  }
}
pub fn read(stop: &UnixStream) -> io::Result<String> {
  transaction(Some(stop), None, None, None).map(|(text, _)| text)
}

#[derive(serde::Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
enum Request {
  Get { id: u64 },
  Set { id: u64, value: u8 },
}

pub fn stream(input: UnixStream, out: crate::server::Output) -> io::Result<()> {
  let session = worker::Session::default();
  let mut target = None;
  let mut sequence = 0;
  for line in BufReader::new(&input).lines() {
    let request: Request = serde_json::from_str(&line?)?;
    let id = match request {
      Request::Get { id } | Request::Set { id, .. } => id,
    };
    if id <= sequence {
      continue;
    }
    sequence = id;
    let result = match request {
      // A set can already be queued behind this read. Invalidate the old
      // target before accepting the replacement on a subsequent refresh.
      Request::Get { .. } => transaction(Some(&input), None, target.as_deref(), Some(&session)),
      Request::Set { value, .. } => match target.as_deref() {
        Some(expected) if value <= 100 => transaction(
          Some(&input),
          Some(&value.to_string()),
          Some(expected),
          Some(&session),
        ),
        _ => Err(io::Error::other("Invalid brightness or missing display")),
      },
    };
    match result {
      Ok((text, detected)) => {
        target = Some(detected);
        out.data(serde_json::json!({"id":id, "text":text, "error":""}))?;
      }
      Err(error) => {
        session.reset();
        target = None;
        out.data(serde_json::json!({"id":id, "text":"", "error":error.to_string()}))?;
      }
    }
  }
  Ok(())
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let value = match args {
    [op] if op == "--ddc-worker" => return native::serve(),
    [op, raw] if op == "--native" => {
      return native::run(
        raw
          .to_str()
          .ok_or_else(|| io::Error::other("Invalid worker request"))?,
      )
    }
    [op] if op == "get" => None,
    [op, value] if op == "set" => Some(
      value
        .to_str()
        .and_then(|s| s.parse::<i32>().ok())
        .ok_or_else(|| io::Error::other("Invalid brightness"))?
        .clamp(0, 100)
        .to_string(),
    ),
    _ => return Err(io::Error::other("Expected brightness get|set LEVEL")),
  };
  println!("{}", transaction(None, value.as_deref(), None, None)?.0);
  Ok(())
}

// A monitor may lack VCP 0x10. Only skip device-specific failures: a stale
// target, disconnect or expired deadline ends the entire transaction.
fn optional<T>(result: io::Result<T>) -> io::Result<Option<T>> {
  match result {
    Ok(value) => Ok(Some(value)),
    Err(e) if e.kind() == io::ErrorKind::Other => Ok(None),
    Err(e) => Err(e),
  }
}

fn transaction(
  stop: Option<&UnixStream>,
  value: Option<&str>,
  expected: Option<&[Device]>,
  session: Option<&worker::Session>,
) -> io::Result<(String, Vec<Device>)> {
  let end = Instant::now() + Duration::from_secs(if value.is_some() { 10 } else { 4 });
  let local = Session::default();
  let calls = Calls {
    end,
    stop,
    session: Some(session.unwrap_or(&local)),
  };
  let mut devices = calls.monitors()?;
  let panel = devices.is_empty();
  if panel {
    devices.push(calls.panel()?);
  }
  if expected.is_some_and(|previous| previous != devices) {
    return Err(io::Error::other("Brightness displays changed"));
  }
  if let Some(level) = value {
    let dir = env::var_os("XDG_RUNTIME_DIR")
      .map(PathBuf::from)
      .unwrap_or_else(|| {
        if panel {
          PathBuf::from("/tmp")
        } else {
          PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(".cache")
        }
      });
    fs::create_dir_all(&dir)?;
    let name = if panel {
      "u_backlight.lock"
    } else {
      "u_monitors_set.lock"
    };
    let lock = fs::OpenOptions::new()
      .create(true)
      .append(true)
      .open(dir.join(name))?;
    flock(&lock, FlockOperation::NonBlockingLockExclusive)?;
    let n = level
      .parse()
      .map_err(|_| io::Error::other("Invalid brightness"))?;
    let mut applied = false;
    for device in &devices {
      applied |= optional(calls.set(device, n))?.is_some();
    }
    if !applied {
      return Err(io::Error::other(
        "No display accepted the brightness change",
      ));
    }
    if panel && crate::settings::load().is_ok_and(|p| p["display"]["linkBrightness"] == true) {
      let _ = query::run_until(
        Command::new("u_keeb-backlight").args(["set", level, "quiet"]),
        end.min(Instant::now() + Duration::from_secs(1)),
        stop,
      );
    }
  }
  let mut sum = 0u64;
  let mut count = 0;
  for device in &devices {
    if let Some(level) = optional(calls.get(device))? {
      sum += u64::from(level);
      count += 1;
    }
  }
  sum
    .checked_div(count)
    .map(|n| (n.to_string(), devices))
    .ok_or_else(|| io::Error::other("Brightness unavailable"))
}

fn restore_level(device: &Device, level: Level, limit: u32) -> bool {
  let calls = Calls::seconds(1);
  if matches!(device, Device::Ddc(_, id) if id.starts_with("cli:"))
    && !calls
      .monitors()
      .is_ok_and(|devices| devices.contains(device))
  {
    return false;
  }
  // Preserve manual adjustments on displays we didn't dim, unless blacked out.
  if level.percentage() <= limit {
    match calls.get(device) {
      Ok(0) => (),
      Ok(_) => return true,
      Err(_) => return false,
    }
  }
  calls.access(device, Some(level)).is_ok()
}

pub fn dim() -> io::Result<()> {
  let stop = crate::server::shutdown_pipe()?;
  let stdin = io::stdin();
  let mut fds = [
    PollFd::new(&stop, PollFlags::IN),
    PollFd::new(&stdin, PollFlags::IN),
  ];
  let mut ended = || poll(&mut fds, Some(&Default::default())).map_or(true, |n| n != 0);
  let limit =
    output(Command::new("/proc/self/exe").args(["settings", "get", "display.lockBrightness"]))
      .and_then(|v| v.parse().ok())
      .filter(|v| *v <= 100)
      .unwrap_or(35);
  let session = Session::default();
  let mut restore = Vec::new();
  let mut lower = |device: Device| {
    if ended() {
      return false;
    }
    if let Some(level) = session
      .seconds(1)
      .access(&device, None)
      .ok()
      .filter(|v| v.percentage() > 0)
    {
      if ended() {
        return false;
      }
      restore.push((device.clone(), level));
      if level.percentage() > limit {
        let _ = session.seconds(1).set(&device, limit);
      }
    }
    !ended()
  };
  if session.seconds(1).panel().map_or(true, &mut lower) {
    if let Ok(devices) = session.seconds(1).monitors() {
      for device in devices {
        if !lower(device) {
          break;
        }
      }
    }
  }
  // Release driver state before waiting; restore must rediscover after sleep.
  drop(session);
  if !ended() {
    let _ = poll(&mut fds, None);
  }
  // Supervisor EOF can beat systemd's unit-wide TERM. Ignore it here and
  // across exec so neither the wait nor the write is interrupted. Each
  // restore still has its own deadline and cannot safely be replayed.
  // SAFETY: SIG_IGN is a valid disposition. This dedicated dim process
  // exits after restoration and no longer needs the shutdown pipe.
  unsafe { libc::signal(libc::SIGTERM, libc::SIG_IGN) };
  for (device, level) in restore {
    if !restore_level(&device, level, limit) {
      eprintln!("Failed to restore display brightness after unlock");
    }
  }
  Ok(())
}

#[test]
fn ignore_invalid_displays_and_maximum_values() {
  assert_eq!(
    buses("Invalid display\n I2C bus: /dev/i2c-0\nDisplay 1\n I2C bus: /dev/i2c-4\n"),
    [4]
  );
  assert_eq!(
    ddc_value("Brightness: current value =   37, max value = 100"),
    Some(37)
  );
  assert_eq!(ddc_value("max value = 100"), None);
  assert_eq!(ddc_value("current value = 101"), None);
}
