//! Opt-in exposure meter. Keep the camera closed between samples: holding
//! a V4L2 event subscription open would itself trigger the camera indicator.
use super::controls;
use crate::settings::home;
use qs_backend::atomic;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{flock, FlockOperation},
  process::{pidfd_open, pidfd_send_signal, Pid, PidfdFlags, Signal},
};
use std::{
  env, fs, io,
  os::fd::{AsRawFd, OwnedFd},
  path::Path,
  process::{Command, Stdio},
  time::Duration,
};

fn ambient() -> io::Result<i64> {
  let file = fs::File::open(env::var_os("CAMERA").unwrap_or_else(|| "/dev/video0".into()))?;
  #[repr(C)]
  struct Control {
    id: u32,
    value: i32,
  }
  let read = |id| {
    let mut c = Control { id, value: 0 };
    // SAFETY: VIDIOC_G_CTRL expects a writable struct v4l2_control.
    // No capture buffers are allocated and streaming is never started.
    if unsafe {
      libc::ioctl(
        file.as_raw_fd(),
        libc::_IOWR::<Control>(b'V' as u32, 27),
        &mut c,
      )
    } < 0
    {
      return Err(io::Error::last_os_error());
    }
    Ok(c.value)
  };
  if read(0x009a0901)? == 1 {
    return Err(io::Error::other("Manual exposure"));
  }
  Ok(index(read(0x009a0902)?))
}
fn index(exposure: i32) -> i64 {
  10000 - i64::from(exposure.clamp(2, 1250) - 2) * 10000 / 1248
}
fn clear(dir: &Path) {
  for name in ["pid", "state"] {
    let _ = fs::remove_file(dir.join(name));
  }
}
fn daemon(dir: &Path) -> io::Result<()> {
  let interval = env::var("POLL")
    .unwrap_or_else(|_| "2".into())
    .parse::<f64>()
    .ok()
    .filter(|v| (0.05..=86400.).contains(v))
    .ok_or_else(|| io::Error::other("Invalid exposure interval"))?;
  let guard = fs::File::create(dir.join("daemon.lock"))?;
  flock(&guard, FlockOperation::NonBlockingLockExclusive)?;
  let stop = crate::server::shutdown_pipe()?;
  let (rx, tx) = std::os::unix::net::UnixStream::pair()?;
  signal_hook::low_level::pipe::register(libc::SIGHUP, tx)?;
  atomic(&dir.join("state"), "1\n")?;
  atomic(&dir.join("pid"), &format!("{}\n", std::process::id()))?;
  let timeout = Duration::from_secs_f64(interval).try_into().unwrap();
  loop {
    if let Ok(ambient) = ambient() {
      if let Ok(current) = controls::current() {
        let delta = 15 + ambient * 85 / 10000 - current;
        if delta.abs() > 3 {
          let _ = controls::set_panel((current + 3 * delta.signum()).clamp(5, 100));
        }
      }
    }
    if !matches!(
      poll(
        &mut [
          PollFd::new(&stop, PollFlags::IN),
          PollFd::new(&rx, PollFlags::IN)
        ],
        Some(&timeout)
      ),
      Ok(0)
    ) {
      break;
    }
  }
  clear(dir);
  Ok(())
}
fn owner(dir: &Path) -> Option<OwnedFd> {
  let pid = fs::read_to_string(dir.join("pid"))
    .ok()?
    .trim()
    .parse::<i32>()
    .ok()
    .filter(|p| *p > 1)?;
  let fd = pidfd_open(Pid::from_raw(pid)?, PidfdFlags::empty()).ok()?;
  let bytes = fs::read(format!("/proc/{pid}/cmdline")).ok()?;
  let args = bytes
    .split(|b| *b == 0)
    .filter_map(|s| std::str::from_utf8(s).ok())
    .collect::<Vec<_>>();
  let ours = match args.as_slice() {
    [exe, "helper", "autobright", "daemon", ""] => Path::new(exe).ends_with("qs-backend"),
    [_, script, "daemon", ""] => ["autobright", "u_autobright"]
      .iter()
      .any(|s| Path::new(script).ends_with(s)),
    _ => false,
  };
  ours.then_some(fd)
}
pub fn run(op: &str) -> io::Result<()> {
  if op == "ambient" {
    let idx = ambient()?;
    println!(
      "{}",
      match idx {
        0 => "0".into(),
        10000 => "1.0000".into(),
        _ => format!(".{idx:04}"),
      }
    );
    return Ok(());
  }
  let dir = home()?.join(".cache/autobright");
  fs::create_dir_all(&dir)?;
  if op == "daemon" {
    return daemon(&dir);
  }
  let guard = fs::File::create(dir.join("control.lock"))?;
  flock(&guard, FlockOperation::LockExclusive)?;
  let running = owner(&dir);
  let start = match op {
    "start" => true,
    "stop" => false,
    "toggle" => running.is_none(),
    "get" => {
      println!("{}", running.is_some());
      return Ok(());
    }
    _ => return Err(io::Error::other("Invalid autobright command")),
  };
  if !start {
    if let Some(fd) = running {
      pidfd_send_signal(&fd, Signal::TERM)?;
      if poll(
        &mut [PollFd::new(&fd, PollFlags::IN)],
        Some(&Duration::from_secs(4).try_into().unwrap()),
      )? == 0
      {
        return Err(io::Error::other("Exposure meter did not stop"));
      }
    }
    clear(&dir);
  } else if running.is_none() {
    clear(&dir);
    let mut child = Command::new("setsid")
      .arg(env::current_exe()?)
      .args(["helper", "autobright", "daemon"])
      .stdin(Stdio::null())
      .stdout(Stdio::null())
      .stderr(Stdio::null())
      .spawn()?;
    for _ in 0..50 {
      if owner(&dir).is_some() {
        return Ok(());
      }
      if child.try_wait()?.is_some() {
        break;
      }
      std::thread::sleep(Duration::from_millis(20));
    }
    let _ = child.kill();
    let _ = child.wait();
    clear(&dir);
    return Err(io::Error::other("Exposure meter failed to start"));
  }
  Ok(())
}

#[test]
fn exposure_scale() {
  assert_eq!(
    [0, 2, 626, 1250, 1500].map(index),
    [10000, 10000, 5000, 0, 0]
  );
}
