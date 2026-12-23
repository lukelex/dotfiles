//! One PID file shared with the Python owner, including across backend changes.
mod native;
use qs_backend::atomic;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{flock, FlockOperation},
  process::{getuid, pidfd_open, pidfd_send_signal, Pid, PidfdFlags, Signal},
};
use serde_json::json;
use std::{
  env, fs,
  io::{self, Read, Write},
  os::{fd::OwnedFd, unix::process::CommandExt},
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::Duration,
};

const WORKER: &str = "qs-backend-usb-automount";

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
  let ours = args == format!("{WORKER}\0usb-storage\0startup\0").as_bytes()
    || argv.next() == Some(b"-a")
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
  let mut cmd = Command::new("/proc/self/exe");
  cmd
    .arg0(WORKER)
    .args(["usb-storage", "startup"])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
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
  let mut register = || -> io::Result<()> {
    atomic(file, &child.id().to_string())?;
    child.stdin.take().unwrap().write_all(b"G")?;
    let mut ready = child.stdout.take().unwrap();
    let mut byte = [0];
    if poll(
      &mut [PollFd::new(&ready, PollFlags::IN)],
      Some(&Duration::from_secs(10).try_into().unwrap()),
    )? == 0
      || ready.read(&mut byte)? != 1
      || byte != [b'R']
    {
      return Err(io::Error::other(
        "USB automount could not subscribe to UDisks2",
      ));
    }
    Ok(())
  };
  if let Err(e) = register() {
    let _ = child.kill();
    let _ = child.wait();
    let _ = fs::remove_file(file);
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
  Err(io::Error::other("USB automounter did not stop"))
}

pub(super) fn apply(change: Option<bool>) -> io::Result<()> {
  let dir = PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into()));
  fs::create_dir_all(&dir)?;
  let file = dir.join(format!("dotfiles-usb-storage-{}.pid", getuid().as_raw()));
  if env::args_os().next().as_deref() == Some(WORKER.as_ref()) {
    return native::watch(&file);
  }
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
  // Login establishes a baseline. Only explicit enable processes it.
  if change.is_some() {
    native::attached()?;
  }
  Ok(())
}
