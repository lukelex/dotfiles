//! Two independent consumers: the session owns automation and recovery; the
//! settings page subscribes to invalidations only while visible or in a trial.
use crate::server::{shutdown_pipe, Output};
mod automation;
mod inventory;
mod layout;
mod transaction;
pub use transaction::run;
type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{
    flock,
    inotify::{self, CreateFlags, ReadFlags, WatchFlags},
    FlockOperation,
  },
  process::{getuid, wait, WaitOptions},
  time::{clock_gettime, ClockId},
};
use sha2::{Digest, Sha256};
use std::{
  env,
  fs::{self, OpenOptions},
  io::{self, BufRead, BufReader, Read},
  mem::MaybeUninit,
  os::{
    fd::OwnedFd,
    unix::{fs::DirBuilderExt, net::UnixStream},
  },
  path::{Path, PathBuf},
  time::{Duration, Instant},
};
use x11rb::{
  connection::Connection,
  protocol::randr::{ConnectionExt, NotifyMask},
  rust_connection::RustConnection,
};

enum Desktop {
  X11(Box<RustConnection>),
  Hypr(UnixStream, Vec<u8>),
}
fn runtime() -> PathBuf {
  env::var_os("XDG_RUNTIME_DIR")
    .map(PathBuf::from)
    .unwrap_or_else(|| "/tmp".into())
}
fn wayland() -> bool {
  env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland")
}

impl Desktop {
  fn connect() -> Option<Self> {
    if wayland() {
      let path = runtime()
        .join("hypr")
        .join(env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?)
        .join(".socket2.sock");
      let socket = UnixStream::connect(path).ok()?;
      socket.set_nonblocking(true).ok()?;
      Some(Self::Hypr(socket, Vec::new()))
    } else {
      let (conn, screen) = x11rb::connect(None).ok()?;
      let mask = NotifyMask::SCREEN_CHANGE | NotifyMask::OUTPUT_CHANGE | NotifyMask::CRTC_CHANGE;
      conn
        .randr_select_input(conn.setup().roots[screen].root, mask)
        .ok()?
        .check()
        .ok()?;
      Some(Self::X11(Box::new(conn)))
    }
  }
  fn drain(&mut self) -> io::Result<bool> {
    let mut changed = false;
    match self {
      Self::X11(conn) => {
        while conn.poll_for_event().map_err(io::Error::other)?.is_some() {
          changed = true
        }
      }
      Self::Hypr(socket, partial) => {
        let mut buf = [0; 4096];
        loop {
          match socket.read(&mut buf) {
            Ok(0) => return Err(io::Error::other("Hyprland disconnected")),
            Ok(n) => {
              for &byte in &buf[..n] {
                if byte == b'\n' {
                  changed |= partial.starts_with(b"monitoradded")
                    || partial.starts_with(b"monitorremoved")
                    || partial.starts_with(b"configreloaded>>");
                  partial.clear();
                } else if partial.len() < 32 {
                  partial.push(byte)
                }
              }
            }
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
            Err(e) => return Err(e),
          }
        }
      }
    }
    Ok(changed)
  }
}

struct Paths {
  dir: PathBuf,
  store: PathBuf,
}

impl Paths {
  fn new() -> io::Result<Self> {
    let session = env::var_os(if wayland() {
      "HYPRLAND_INSTANCE_SIGNATURE"
    } else {
      "DISPLAY"
    })
    .unwrap_or_default();
    let key = format!("{:x}", Sha256::digest(session.as_encoded_bytes()));
    let dir = runtime().join(format!(
      "dotfiles-monitors-{}-{}",
      getuid().as_raw(),
      &key[..12]
    ));
    fs::DirBuilder::new()
      .recursive(true)
      .mode(0o700)
      .create(&dir)?;
    let store = env::var_os("DOTFILES_MONITOR_PROFILES")
      .map(PathBuf::from)
      .unwrap_or_else(|| {
        PathBuf::from(env::var_os("HOME").unwrap_or_default())
          .join("dotfiles/linux/config/system-settings/monitor-profiles.json")
      });
    let store = std::path::absolute(store)?;
    Ok(Self { dir, store })
  }
}
struct Events {
  desktop: Option<Desktop>,
  notify: Option<OwnedFd>,
  paths: Paths,
}
impl Events {
  fn new() -> io::Result<Self> {
    let paths = Paths::new()?;
    let notify = (|| -> io::Result<OwnedFd> {
      let fd = inotify::init(CreateFlags::NONBLOCK | CreateFlags::CLOEXEC)?;
      let mask = WatchFlags::CLOSE_WRITE
        | WatchFlags::DELETE
        | WatchFlags::MOVED_TO
        | WatchFlags::MOVED_FROM;
      inotify::add_watch(&fd, &paths.dir, mask)?;
      inotify::add_watch(
        &fd,
        paths
          .store
          .parent()
          .ok_or_else(|| io::Error::other("Invalid monitor store"))?,
        mask,
      )?;
      Ok(fd)
    })()
    .ok();
    Ok(Self {
      desktop: Desktop::connect(),
      notify,
      paths,
    })
  }

  fn drain(&mut self, settings: bool) -> io::Result<bool> {
    let mut changed = false;
    if let Some(desktop) = &mut self.desktop {
      match desktop.drain() {
        Ok(dirty) => changed = dirty,
        Err(_) => {
          self.desktop = None;
          changed = true
        }
      }
    }
    if let Some(fd) = &self.notify {
      let mut buf = [MaybeUninit::uninit(); 4096];
      let mut reader = inotify::Reader::new(fd, &mut buf);
      loop {
        match reader.next() {
          Ok(event) => {
            changed |= event.events().contains(ReadFlags::QUEUE_OVERFLOW);
            if let Some(name) = event.file_name() {
              let name = name.to_bytes();
              changed |= matches!(name, b"hold" | b"pending")
                || (settings && name == b"automation-error")
                || self
                  .paths
                  .store
                  .file_name()
                  .is_some_and(|n| n.as_encoded_bytes() == name);
            }
          }
          Err(rustix::io::Errno::AGAIN) => break,
          Err(e) => return Err(e.into()),
        }
      }
    }
    Ok(changed)
  }

  // None means shutdown. Ignore unrelated compositor messages without
  // extending the recovery deadline; batch display changes for 200ms.
  fn next(
    &mut self,
    stop: &UnixStream,
    settings: bool,
    period: Duration,
  ) -> io::Result<Option<bool>> {
    let mut deadline = Instant::now() + period;
    let mut changed = false;
    loop {
      if self.drain(settings)? && !changed {
        deadline = deadline.min(Instant::now() + Duration::from_millis(200));
        changed = true;
      }
      let mut fds = vec![PollFd::new(stop, PollFlags::IN)];
      if let Some(fd) = &self.notify {
        fds.push(PollFd::new(fd, PollFlags::IN))
      }
      match &self.desktop {
        Some(Desktop::X11(conn)) => fds.push(PollFd::new(conn.stream(), PollFlags::IN)),
        Some(Desktop::Hypr(socket, _)) => fds.push(PollFd::new(socket, PollFlags::IN)),
        None => {}
      }
      let timeout = deadline
        .saturating_duration_since(Instant::now())
        .try_into()
        .unwrap();
      match poll(&mut fds, Some(&timeout)) {
        Err(rustix::io::Errno::INTR) => continue,
        r => r?,
      };
      if !fds[0].revents().is_empty() {
        return Ok(None);
      }
      if Instant::now() >= deadline {
        if self.desktop.is_none() {
          self.desktop = Desktop::connect()
        }
        return Ok(Some(changed));
      }
    }
  }
}

// Keep transactions and the rollback guard independent of the server lifetime.
pub fn snapshots(input: UnixStream, out: Output) -> io::Result<()> {
  for request in BufReader::new(input).lines() {
    if request? != "{}" {
      out.data(serde_json::json!({"error":"Expected an empty snapshot request."}))?;
      continue;
    }
    let result = Paths::new()
      .map_err(Into::into)
      .and_then(|paths| paths.snapshot());
    match result {
      // Preserve the CLI text contract for cheap duplicate checks in QML.
      Ok(snapshot) => out.data(serde_json::json!({"text":snapshot.to_string()}))?,
      Err(error) => out.data(serde_json::json!({"error":error.to_string()}))?,
    }
  }
  Ok(())
}

pub fn stream(stop: UnixStream, out: Output) -> io::Result<()> {
  let mut events = Events::new()?;
  out.data("ready")?;
  loop {
    let seconds = if events.desktop.is_some() && events.notify.is_some() {
      30
    } else {
      2
    };
    if events
      .next(&stop, true, Duration::from_secs(seconds))?
      .is_none()
    {
      return Ok(());
    }
    out.data("changed")?;
  }
}

fn session_alive() -> bool {
  let sessions = Path::new("/run/systemd/sessions");
  if let Some(id) = env::var_os("XDG_SESSION_ID").filter(|id| !id.is_empty()) {
    if sessions.is_dir() && !sessions.join(id).exists() {
      return false;
    }
  }
  !wayland() || !env::var_os("WAYLAND_DISPLAY").is_some_and(|name| !runtime().join(name).exists())
}

fn signature(events: &Paths) -> [u8; 32] {
  let mut paths = vec![
    events.store.clone(),
    events.dir.join("hold"),
    events.dir.join("pending"),
  ];
  for path in ["/sys/class/drm", "/proc/acpi/button/lid"] {
    for entry in fs::read_dir(path).into_iter().flatten().flatten() {
      let dir = entry.path();
      if path.ends_with("lid") {
        paths.push(dir.join("state"))
      } else if entry.file_name().as_encoded_bytes().contains(&b'-') {
        paths.extend([dir.join("status"), dir.join("edid")]);
      }
    }
  }
  paths.sort_unstable();
  let mut hash = Sha256::new();
  for path in paths {
    if let Ok(data) = fs::read(&path) {
      hash.update(path.as_os_str().as_encoded_bytes());
      hash.update(data.len().to_ne_bytes());
      hash.update(data);
    }
  }
  hash.finalize().into()
}

fn expired(dir: &Path) -> bool {
  let Ok(bytes) = fs::read(dir.join("pending")) else {
    return false;
  };
  let now = clock_gettime(ClockId::Monotonic);
  serde_json::from_slice::<serde_json::Value>(&bytes)
    .ok()
    .and_then(|p| p["monotonicDeadline"].as_f64())
    .map_or(true, |t| t <= now.tv_sec as f64 + now.tv_nsec as f64 / 1e9)
}

pub fn watch(defer: bool) -> io::Result<()> {
  let stop = shutdown_pipe()?;
  let mut events = Events::new()?;
  let lock = OpenOptions::new()
    .append(true)
    .create(true)
    .open(events.paths.dir.join("watch.lock"))?;
  match flock(&lock, FlockOperation::NonBlockingLockExclusive) {
    Err(rustix::io::Errno::WOULDBLOCK) => return Ok(()),
    r => r?,
  }
  let mut mode = if defer { "defer" } else { "start" };
  let mut previous = String::new();
  let mut last = None;
  let mut changed = true;
  let result = loop {
    if !session_alive() {
      break Ok(());
    }
    while let Ok(Some(_)) = wait(WaitOptions::NOHANG) {
      changed = true
    }
    let current = signature(&events.paths);
    if changed || last != Some(current) || expired(&events.paths.dir) {
      match events.paths.step(mode, &previous) {
        Ok(value) => {
          mode = "update";
          previous = value;
          last = Some(current)
        }
        Err(e) if e.to_string().to_lowercase().contains("open display") => break Ok(()),
        Err(e) => {
          eprintln!("Display reconciliation: {e}");
          last = None
        }
      }
    }
    match events.next(&stop, false, Duration::from_secs(3)) {
      Ok(Some(event)) => changed = event,
      Ok(None) => break Ok(()),
      Err(e) => break Err(e),
    }
  };
  if wayland() {
    events.paths.step("stop", "").map_err(io::Error::other)?;
    while let Ok(Some(_)) = wait(WaitOptions::NOHANG) {}
  }
  result
}
