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
  number.split(',').next()?.trim().parse().ok()
}
#[derive(Clone, Copy)]
enum Device {
  Panel,
  Ddc(u32),
}
pub fn read(stop: &UnixStream) -> io::Result<String> {
  transaction(Some(stop), None, None).map(|(text, _)| text)
}

#[derive(serde::Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
enum Request {
  Get { id: u64 },
  Set { id: u64, value: u8 },
}

pub fn stream(input: UnixStream, out: crate::server::Output) -> io::Result<()> {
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
      Request::Get { .. } => transaction(Some(&input), None, target.as_deref()),
      Request::Set { value, .. } => match target.as_deref() {
        Some(expected) if value <= 100 => {
          transaction(Some(&input), Some(&value.to_string()), Some(expected))
        }
        _ => Err(io::Error::other("Invalid brightness or missing display")),
      },
    };
    match result {
      Ok((text, detected)) => {
        target = Some(detected);
        out.data(serde_json::json!({"id":id, "text":text, "error":""}))?;
      }
      Err(error) => {
        target = None;
        out.data(serde_json::json!({"id":id, "text":"", "error":error.to_string()}))?;
      }
    }
  }
  Ok(())
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let value = match args {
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
  println!("{}", transaction(None, value.as_deref(), None)?.0);
  Ok(())
}

fn transaction(
  stop: Option<&UnixStream>,
  value: Option<&str>,
  expected: Option<&[u8]>,
) -> io::Result<(String, Vec<u8>)> {
  let end = Instant::now() + Duration::from_secs(if value.is_some() { 10 } else { 4 });
  let call = |cmd: &mut Command| query::run_until(cmd, end, stop);
  let detected = match call(Command::new("ddcutil").arg("detect")) {
    Ok(out) => out.stdout,
    Err(e) if e.kind() == io::ErrorKind::NotFound => Vec::new(),
    Err(e) => return Err(e),
  };
  // Compare the whole discovery including EDID: a replacement can reuse a bus.
  if expected.is_some_and(|previous| previous != detected) {
    return Err(io::Error::other("Brightness displays changed"));
  }
  let external = buses(&String::from_utf8_lossy(&detected));
  if let Some(level) = value {
    let panel = external.is_empty();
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
    if panel {
      if !call(Command::new("light").args(["-S", level]))?
        .status
        .success()
      {
        return Err(io::Error::other("Could not set panel brightness"));
      }
      // The same discovery already established there are no external displays.
      if crate::settings::load().is_ok_and(|p| p["display"]["linkBrightness"] == true) {
        let _ = query::run(
          Command::new("u_keeb-backlight").args(["set", level, "quiet"]),
          1,
          None,
        );
      }
    } else {
      let mut applied = false;
      for bus in &external {
        applied |=
          call(Command::new("ddcutil").args([&format!("--bus={bus}"), "setvcp", "10", level]))?
            .status
            .success();
      }
      if !applied {
        return Err(io::Error::other(
          "No display accepted the brightness change",
        ));
      }
    }
  }
  let mut sum = 0u64;
  let mut count = 0;
  for bus in external.iter() {
    let out = call(Command::new("ddcutil").args([&format!("--bus={bus}"), "getvcp", "10"]))?;
    if let Some(level) =
      ddc_value(&String::from_utf8_lossy(&out.stdout)).filter(|_| out.status.success())
    {
      sum += u64::from(level);
      count += 1;
    }
  }
  if external.is_empty() {
    let out = call(Command::new("light").arg("-G"))?;
    if let Some(level) = String::from_utf8_lossy(&out.stdout)
      .trim()
      .split('.')
      .next()
      .and_then(|s| s.parse::<u32>().ok())
      .filter(|_| out.status.success())
    {
      return Ok((level.to_string(), detected));
    }
  }
  sum
    .checked_div(count)
    .map(|n| (n.to_string(), detected))
    .ok_or_else(|| io::Error::other("Brightness unavailable"))
}
impl Device {
  fn get(self) -> Option<u32> {
    match self {
      Self::Panel => output(Command::new("light").arg("-G"))?
        .split('.')
        .next()?
        .parse()
        .ok(),
      Self::Ddc(bus) => ddc_value(&output(Command::new("ddcutil").args([
        &format!("--bus={bus}"),
        "getvcp",
        "10",
      ]))?),
    }
  }
  fn set(self, level: u32) -> bool {
    let mut cmd = match self {
      Self::Panel => {
        let mut c = Command::new("light");
        c.arg("-S");
        c
      }
      Self::Ddc(bus) => {
        let mut c = Command::new("ddcutil");
        c.args([&format!("--bus={bus}"), "setvcp", "10"]);
        c
      }
    };
    output(cmd.arg(level.to_string())).is_some()
  }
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
      .unwrap_or(5);
  let mut restore = Vec::new();
  let mut lower = |device: Device| {
    if ended() {
      return false;
    }
    if let Some(level) = device.get().filter(|v| *v > limit) {
      if ended() {
        return false;
      }
      restore.push((device, level));
      device.set(limit);
    }
    !ended()
  };
  if lower(Device::Panel) {
    if let Some(text) = output(Command::new("ddcutil").arg("detect")) {
      for bus in buses(&text) {
        if !lower(Device::Ddc(bus)) {
          break;
        }
      }
    }
  }
  if !ended() {
    let _ = poll(&mut fds, None);
  }
  for (device, level) in restore {
    // EOF can start restoration just before systemd sends TERM to the
    // entire unit, including the first light/ddcutil process.
    if !device.set(level) {
      std::thread::sleep(Duration::from_millis(200));
      if !device.set(level) {
        eprintln!("Failed to restore display brightness after unlock");
      }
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
}
