//! One PID file shared with the Python owner, including across backend changes.
use qs_backend::{atomic, query};
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{flock, FlockOperation},
  process::{getuid, pidfd_open, pidfd_send_signal, Pid, PidfdFlags, Signal},
};
use serde_json::json;
use std::{
  env, fs, io,
  os::{fd::OwnedFd, unix::process::CommandExt},
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::Duration,
};

fn managed(file: &Path) -> io::Result<Option<OwnedFd>> {
  let raw = match fs::read_to_string(file) {
    Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
    other => other?,
  };
  let Some(pid) = raw
    .trim()
    .parse::<i32>()
    .ok()
    .filter(|v| *v > 1)
    .and_then(Pid::from_raw)
  else {
    return Ok(None);
  };
  let fd = match pidfd_open(pid, PidfdFlags::empty()) {
    Err(rustix::io::Errno::SRCH) => return Ok(None),
    other => other?,
  };
  // A stale PID can refer to an unrelated process. udiskie may have a
  // Python interpreter in argv[0], so check the final command and flag.
  let args = fs::read(format!("/proc/{}/cmdline", pid.as_raw_pid())).unwrap_or_default();
  let mut argv = args.split(|b| *b == 0).rev().filter(|s| !s.is_empty());
  let ours = argv.next() == Some(b"-a")
    && argv
      .next()
      .and_then(|arg| arg.rsplit(|b| *b == b'/').next())
      == Some(b"udiskie");
  Ok(ours.then_some(fd))
}

fn start(file: &Path) -> io::Result<()> {
  match fs::remove_file(file) {
    Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
    _ => {}
  }
  let mut cmd = Command::new("udiskie");
  cmd
    .arg("-a")
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .stderr(Stdio::null());
  // SAFETY: setsid is async-signal-safe and no locks or heap operations
  // are needed between fork and exec.
  unsafe {
    cmd.pre_exec(|| {
      if libc::setsid() < 0 {
        Err(io::Error::last_os_error())
      } else {
        Ok(())
      }
    });
  }
  let mut child = cmd.spawn()?;
  let register = || -> io::Result<()> {
    let pid = Pid::from_raw(child.id() as i32).unwrap();
    let fd = pidfd_open(pid, PidfdFlags::empty())?;
    if poll(
      &mut [PollFd::new(&fd, PollFlags::IN)],
      Some(&Duration::from_millis(50).try_into().unwrap()),
    )? > 0
    {
      return Err(io::Error::other("udiskie exited during startup"));
    }
    atomic(file, &child.id().to_string())
  };
  if let Err(e) = register() {
    let _ = child.kill();
    let _ = child.wait();
    return Err(e);
  }
  Ok(())
}

fn stop(fd: &OwnedFd) -> io::Result<()> {
  for signal in [Signal::TERM, Signal::KILL] {
    match pidfd_send_signal(fd, signal) {
      Err(rustix::io::Errno::SRCH) => return Ok(()),
      other => other?,
    }
    if poll(
      &mut [PollFd::new(fd, PollFlags::IN)],
      Some(&Duration::from_secs(1).try_into().unwrap()),
    )? > 0
    {
      return Ok(());
    }
  }
  Err(io::Error::other("udiskie did not stop"))
}

pub(super) fn apply(change: Option<bool>) -> io::Result<()> {
  let dir = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into()));
  fs::create_dir_all(&dir)?;
  let file = dir.join(format!("dotfiles-usb-storage-{}.pid", getuid().as_raw()));
  let lock = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .open(file.with_extension("lock"))?;
  flock(&lock, FlockOperation::LockExclusive)?;
  if let Some(enabled) = change {
    crate::settings::update(json!({"storage.usbAutomount":enabled}), None)?;
  } else if !super::preference()? {
    return Ok(());
  }
  let current = managed(&file)?;
  if change == Some(false) {
    if let Some(fd) = current {
      stop(&fd)?;
    }
    return match fs::remove_file(file) {
      Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
      result => result,
    };
  }
  if current.is_none() {
    start(&file)?;
  }
  // Only explicit enable mounts already attached partitions. udiskie may
  // win the race for any one of them; keep attempting the others.
  if change.is_some() {
    for disk in super::query(
      &["lsblk", "--json", "--tree", "--output", "PATH,TYPE,TRAN"],
      "blockdevices",
    )? {
      if disk["type"] != "disk" || disk["tran"] != "usb" {
        continue;
      }
      for part in disk["children"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| p["type"] == "part")
      {
        let path =
          super::text(part, "path").ok_or_else(|| io::Error::other("Missing partition path"))?;
        query::run(
          Command::new("udisksctl").args(["mount", "--block-device", path]),
          30,
          None,
        )?;
      }
    }
  }
  Ok(())
}
