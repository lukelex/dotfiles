use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::inotify::{self, CreateFlags, WatchFlags},
  fs::{readlinkat_raw, RawDir},
};
use std::{
  collections::{BTreeMap, BTreeSet},
  fs, io,
  mem::MaybeUninit,
  os::fd::{AsFd, OwnedFd},
  os::unix::ffi::OsStrExt,
  path::{Path, PathBuf},
  thread,
  time::{Duration, Instant},
};

type Devices = BTreeMap<PathBuf, String>;

pub(crate) mod pids;

#[cfg(test)]
mod tests;

pub fn cameras(sys: &Path) -> io::Result<Devices> {
  inventory(sys).map(|(devices, _)| devices)
}

fn inventory(sys: &Path) -> io::Result<(Devices, bool)> {
  let mut devices = Devices::new();
  let mut complete = true;
  let nodes = match fs::read_dir(sys) {
    Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok((devices, false)),
    result => result?,
  };
  for node in nodes {
    let Ok(node) = node else {
      complete = false;
      continue;
    };
    if !node.file_name().as_encoded_bytes().starts_with(b"video") {
      continue;
    }
    let index = read_label(&node.path().join("index"));
    if index.as_deref() != Some("0") {
      complete &= index.is_some_and(|s| s.parse::<u32>().is_ok());
      continue;
    }
    let path = Path::new("/dev").join(node.file_name());
    let name = read_label(&node.path().join("name")).unwrap_or_else(|| {
      complete = false;
      path.display().to_string()
    });
    devices.insert(path, name);
  }
  Ok((devices, complete))
}

fn read_label(path: &Path) -> Option<String> {
  fs::read_to_string(path)
    .ok()
    .map(|s| s.trim().to_owned())
    .filter(|s| !s.is_empty())
}

fn basename(path: &str) -> &str {
  path.rsplit('/').next().unwrap_or_default()
}

fn application(pid: &Path) -> Option<String> {
  let bytes = fs::read(pid.join("cmdline")).unwrap_or_default();
  let command = String::from_utf8_lossy(&bytes);
  let mut args = command.split('\0');
  let executable = args.next().unwrap_or_default();
  let settings = |s: &str| matches!(basename(s), "cameractrlsgtk" | "cameractrlsgtk4");
  if settings(executable)
    || (basename(executable).starts_with("python") && settings(args.next().unwrap_or_default()))
  {
    return None;
  }
  let name = fs::read_link(pid.join("exe"))
    .ok()
    .and_then(|p| {
      p.file_name().map(|n| {
        n.to_string_lossy()
          .trim_end_matches(" (deleted)")
          .to_owned()
      })
    })
    .or_else(|| {
      (!executable.is_empty()).then(|| basename(executable.split(" --").next().unwrap()).to_owned())
    })
    .or_else(|| read_label(&pid.join("comm")))
    .unwrap_or_else(|| "Unknown application".into());
  (name != "openeffectsd").then_some(name)
}

#[derive(serde::Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "camelCase")]
pub struct Usage {
  name: String,
  device_path: PathBuf,
  device_name: String,
}

pub fn consumers(devices: &Devices, proc: &Path) -> io::Result<BTreeSet<Usage>> {
  let mut users = BTreeSet::new();
  if devices.is_empty() {
    return Ok(users);
  }
  // An extra byte distinguishes a longer link sharing a camera's prefix.
  let mut target = vec![0; devices.keys().map(|p| p.as_os_str().len()).max().unwrap() + 1];
  let mut entries = [MaybeUninit::uninit(); 8192];
  pids::visit(proc, |pid| {
    // Processes may exit mid-scan or belong to another user.
    let Ok(fds) = fs::File::open(pid.join("fd")) else {
      return;
    };
    let mut app = None;
    // Resolve relative to the open directory, reusing both buffers across PIDs.
    let mut dir = RawDir::new(&fds, &mut entries);
    while let Some(Ok(fd)) = dir.next() {
      if fd.file_name().to_bytes().starts_with(b".") {
        continue;
      }
      let Ok(len) = readlinkat_raw(&fds, fd.file_name(), &mut target[..]) else {
        continue;
      };
      if len == target.len() {
        continue;
      }
      let path = Path::new(std::ffi::OsStr::from_bytes(&target[..len]));
      if let Some(label) = devices.get(path) {
        let Some(name) = app.get_or_insert_with(|| application(pid)) else {
          break;
        };
        users.insert(Usage {
          name: name.clone(),
          device_path: path.to_owned(),
          device_name: label.clone(),
        });
      }
    }
  })?;
  Ok(users)
}

// UVC registers its character devices with uvc_fops.owner = THIS_MODULE.
// chrdev_open pins that module until the final fput, including across dup,
// fork and descriptor passing. Only zero is conclusive: metadata nodes and
// other cameras can keep the same module pinned without using this camera.
pub(crate) fn uvc_idle(sys: &Path, devices: &Devices) -> bool {
  !devices.is_empty()
    && devices.keys().all(|path| {
      let Some(node) = path.file_name() else {
        return false;
      };
      let module = sys.join(node).join("device/driver/module");
      fs::read_link(&module).is_ok_and(|owner| owner.ends_with("uvcvideo"))
        && read_label(&module.join("refcnt")).as_deref() == Some("0")
    })
}

struct Monitor {
  fd: Option<OwnedFd>,
  watches: BTreeMap<PathBuf, i32>,
  deadline: Instant,
  users: BTreeSet<Usage>,
}

impl Monitor {
  fn new() -> Self {
    Self {
      fd: inotify::init(CreateFlags::NONBLOCK | CreateFlags::CLOEXEC).ok(),
      watches: BTreeMap::new(),
      deadline: Instant::now(),
      users: BTreeSet::new(),
    }
  }

  fn wait(&self, delay: Duration, control: &impl AsFd) -> io::Result<Option<bool>> {
    let mut fds = [
      PollFd::new(control, PollFlags::empty()),
      PollFd::new(control, PollFlags::empty()),
    ];
    if let Some(fd) = &self.fd {
      fds[1] = PollFd::new(fd, PollFlags::IN);
    }
    poll(&mut fds, Some(&delay.try_into().unwrap()))?;
    if !fds[0].revents().is_empty() {
      return Ok(None);
    }
    if fds[1].revents().is_empty() {
      return Ok(Some(false));
    }
    // Coalesce bursts and let open() install its descriptor before scanning.
    thread::sleep(Duration::from_millis(50));
    rustix::io::read(self.fd.as_ref().unwrap(), &mut [0u8; 4096][..])?;
    Ok(Some(true))
  }

  fn sample(
    &mut self,
    sys: &Path,
    devices: &Devices,
    proc: &Path,
    changed: bool,
  ) -> io::Result<bool> {
    // Watch before scanning. Never open a camera to determine usage.
    let mut watches = BTreeMap::new();
    if let Some(fd) = &self.fd {
      for path in devices.keys() {
        if let Ok(id) = inotify::add_watch(
          fd,
          path,
          WatchFlags::OPEN | WatchFlags::CLOSE_WRITE | WatchFlags::CLOSE_NOWRITE,
        ) {
          watches.insert(path.clone(), id);
        }
      }
      for id in self.watches.values() {
        if !watches.values().any(|new| new == id) {
          let _ = inotify::remove_watch(fd, *id);
        }
      }
    }
    let force = changed
      || watches.len() != devices.len()
      || watches != self.watches
      || !self.users.is_empty();
    self.watches = watches;
    let now = Instant::now();
    if !force && now < self.deadline {
      return Ok(false);
    }
    self.deadline = now + Duration::from_secs(4);
    if !force && uvc_idle(sys, devices) {
      return Ok(false);
    }
    self.users = consumers(devices, proc)?;
    Ok(true)
  }
}

pub fn observe(sys: &Path, proc: &Path) -> io::Result<()> {
  stream(sys, proc, &io::stdout(), crate::server::Output::default())
}

// The locker needs only activity changes. The desktop service still needs
// its one-second watchdog heartbeat and detailed application list.
pub fn lock_activity(sys: &Path, proc: &Path) -> io::Result<()> {
  use io::Write;
  let mut monitor = Monitor::new();
  let mut changed = true;
  let mut previous = None;
  let stdout = io::stdout();
  // New nodes can appear before their sysfs metadata is populated. Keep
  // the normal reconciliation deadline even with a working hotplug watch.
  let hotplug = monitor.fd.as_ref().is_some_and(|fd| {
    inotify::add_watch(fd, "/dev", WatchFlags::CREATE | WatchFlags::MOVED_TO).is_ok()
  });
  loop {
    let (devices, complete) = inventory(sys)?;
    monitor.sample(sys, &devices, proc, changed)?;
    let active = !monitor.users.is_empty();
    if previous != Some(active) {
      writeln!(stdout.lock(), "{active}")?;
      previous = Some(active);
    }
    let delay = lock_delay(hotplug && complete && monitor.watches.len() == devices.len(), active);
    let Some(event) = monitor.wait(delay, &stdout)? else {
      return Ok(());
    };
    changed = event;
  }
}

fn lock_delay(covered: bool, active: bool) -> Duration {
  Duration::from_secs(if covered && !active { 4 } else { 1 })
}

pub fn stream(
  sys: &Path,
  proc: &Path,
  control: &impl AsFd,
  out: crate::server::Output,
) -> io::Result<()> {
  let mut monitor = Monitor::new();
  let mut changed = true;
  let mut stamp = None;
  loop {
    let start = Instant::now();
    // Device opens and closes wake inotify. On quiet heartbeats avoid
    // reopening every sysfs attribute; hotplug changes the directory
    // timestamps. Never cache an empty, active or incompletely watched set.
    let current = fs::metadata("/dev")
      .and_then(|d| Ok((d.modified()?, fs::metadata(sys)?.modified()?)))
      .ok();
    if changed || current.is_none() || current != stamp || start >= monitor.deadline {
      let (devices, complete) = inventory(sys)?;
      monitor.sample(sys, &devices, proc, changed)?;
      stamp = if complete
        && !devices.is_empty()
        && monitor.users.is_empty()
        && monitor.watches.len() == devices.len()
      {
        current
      } else {
        None
      };
    }
    // WebcamService's watchdog requires a heartbeat even when idle.
    out.data(&monitor.users)?;
    let Some(next) = monitor.wait(
      Duration::from_secs(1).saturating_sub(start.elapsed()),
      control,
    )?
    else {
      return Ok(());
    };
    changed = next;
  }
}
