//! Independent Type=notify service. The locker, not the UI or a timer, owns
//! readiness. Never release the caller's delay inhibitor on a failed start.
use dbus::{
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
  Path,
};
use qs_backend::query;
use rustix::{
  event::{poll, PollFd, PollFlags},
  io::{fcntl_setfd, FdFlags},
  pipe::pipe,
  process::{pidfd_open, Pid, PidfdFlags},
};
use std::{
  env,
  ffi::OsStr,
  fs, io,
  os::{
    fd::{AsFd, AsRawFd, OwnedFd},
    linux::net::SocketAddrExt,
    unix::net::{SocketAddr, UnixDatagram},
  },
  path::PathBuf,
  process::{Command, Stdio},
  thread,
  time::{Duration, Instant},
};

const UNIT: &str = "dotfiles-lock.service";
const SECOND: Duration = Duration::from_secs(1);
pub mod backdrop;
mod notifications;
pub mod policy;
mod theme;
mod widgets;
pub(crate) use widgets::quote;

fn pidfd(pid: u32) -> io::Result<OwnedFd> {
  let pid = Pid::from_raw(pid as i32)
    .filter(|_| pid <= i32::MAX as u32)
    .ok_or_else(|| io::Error::other("Invalid locker PID"))?;
  Ok(pidfd_open(pid, PidfdFlags::empty())?)
}

fn signaled(fd: &impl AsFd, timeout: Option<Duration>) -> io::Result<bool> {
  let mut fds = [PollFd::new(fd, PollFlags::IN)];
  let timeout = timeout.map(|d| d.try_into().unwrap());
  Ok(poll(&mut fds, timeout.as_ref())? > 0)
}

fn client() -> io::Result<OwnedFd> {
  let session = env::var("XDG_SESSION_ID").map_err(io::Error::other)?;
  let bus = Connection::new_session().map_err(io::Error::other)?;
  let manager = bus.with_proxy(
    "org.freedesktop.systemd1",
    "/org/freedesktop/systemd1",
    SECOND,
  );
  let vars: Vec<String> = manager
    .get("org.freedesktop.systemd1.Manager", "Environment")
    .map_err(io::Error::other)?;
  if session.is_empty() || !vars.contains(&format!("XDG_SESSION_ID={session}")) {
    return Err(io::Error::other(
      "Graphical session environment is not initialized",
    ));
  }
  drop(vars);
  // Wait for systemd's complete start job, including any concurrent request.
  qs_backend::systemd::service("start", UNIT, 18, None)?;
  let (path,): (Path<'static>,) = manager
    .method_call("org.freedesktop.systemd1.Manager", "GetUnit", (UNIT,))
    .map_err(io::Error::other)?;
  let unit = bus.with_proxy("org.freedesktop.systemd1", path, SECOND);
  let main_pid = || -> io::Result<u32> {
    unit
      .get("org.freedesktop.systemd1.Service", "MainPID")
      .map_err(io::Error::other)
  };
  let pid = main_pid()?;
  let fd = pidfd(pid)?;
  let state: String = unit
    .get("org.freedesktop.systemd1.Unit", "ActiveState")
    .map_err(io::Error::other)?;
  if state != "active" || pid != main_pid()? || signaled(&fd, Some(Duration::ZERO))? {
    return Err(io::Error::other(
      "Locker exited before sleep readiness was checked",
    ));
  }
  Ok(fd)
}

fn request(wait: bool) -> io::Result<()> {
  // XSS_SLEEP_LOCK_FD is inherited from xss-lock, not a descriptor opened
  // by the bus or by a child. Set CLOEXEC before opening any other files.
  let inherited = env::var("XSS_SLEEP_LOCK_FD").ok().filter(|v| !v.is_empty());
  let delay = if let Some(raw) = inherited {
    let fd = raw
      .parse::<i32>()
      .ok()
      .filter(|fd| *fd >= 3)
      .ok_or_else(|| io::Error::other("Invalid delay descriptor"))?;
    // SAFETY: fcntl checks the inherited descriptor and never dereferences a pointer.
    if unsafe { libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC) } < 0 {
      return Err(io::Error::last_os_error());
    }
    Some(fd)
  } else {
    None
  };
  let supervisor = match client() {
    Ok(fd) => fd,
    Err(e) => {
      if delay.is_some() {
        thread::sleep(Duration::from_secs(15));
      }
      return Err(e);
    }
  };
  if let Some(fd) = delay {
    // SAFETY: this is the validated, still-open xss-lock descriptor above.
    unsafe {
      libc::close(fd);
    }
  }
  if wait {
    signaled(&supervisor, None)?;
  }
  Ok(())
}

fn hypridle(bus: &Connection) -> io::Result<String> {
  let dbus = bus.with_proxy("org.freedesktop.DBus", "/org/freedesktop/DBus", SECOND);
  let (owner,): (String,) = dbus
    .method_call(
      "org.freedesktop.DBus",
      "GetNameOwner",
      ("org.freedesktop.ScreenSaver",),
    )
    .map_err(io::Error::other)?;
  let (pid,): (u32,) = dbus
    .method_call(
      "org.freedesktop.DBus",
      "GetConnectionUnixProcessID",
      (&owner,),
    )
    .map_err(io::Error::other)?;
  let proc = PathBuf::from("/proc").join(pid.to_string());
  let signature = env::var("HYPRLAND_INSTANCE_SIGNATURE").map_err(io::Error::other)?;
  let expected = format!("HYPRLAND_INSTANCE_SIGNATURE={signature}");
  if signature.is_empty()
    || fs::read_link(proc.join("exe"))?.file_name() != Some(OsStr::new("hypridle"))
    || !fs::read(proc.join("environ"))?
      .split(|b| *b == 0)
      .any(|line| line == expected.as_bytes())
  {
    return Err(io::Error::other(
      "ScreenSaver owner does not match this compositor",
    ));
  }
  Ok(owner)
}

fn ready(child: &OwnedFd, pipe: Option<OwnedFd>) -> io::Result<bool> {
  let end = Instant::now() + Duration::from_secs(12);
  if let Some(reader) = pipe {
    let mut fds = [
      PollFd::new(child, PollFlags::IN),
      PollFd::new(&reader, PollFlags::IN),
    ];
    poll(&mut fds, Some(&Duration::from_secs(12).try_into().unwrap()))?;
    if !fds[0].revents().is_empty()
      || fds[1].revents().is_empty()
      || rustix::io::read(&reader, &mut [0u8; 1][..])? != 0
    {
      return Ok(false);
    }
    // A failed exec also produces EOF; never treat an exiting process as ready.
    return Ok(!signaled(child, Some(Duration::from_millis(50)))?);
  }
  // hypridle's GetActive reflects hyprland-lock-notify, not LockedHint.
  // It doesn't guarantee a signal, so retry only during the startup budget.
  let bus = Connection::new_session().map_err(io::Error::other)?;
  while Instant::now() < end {
    if let Ok(owner) = hypridle(&bus) {
      let proxy = bus.with_proxy(&owner, "/org/freedesktop/ScreenSaver", SECOND);
      let result: Result<(bool,), _> =
        proxy.method_call("org.freedesktop.ScreenSaver", "GetActive", ());
      if matches!(result, Ok((true,))) && hypridle(&bus).is_ok_and(|current| current == owner) {
        return Ok(Instant::now() < end && !signaled(child, Some(Duration::ZERO))?);
      }
    }
    if signaled(child, Some(Duration::from_millis(50)))? {
      break;
    }
  }
  Ok(false)
}

fn notify() -> io::Result<()> {
  let name =
    env::var_os("NOTIFY_SOCKET").ok_or_else(|| io::Error::other("Missing NOTIFY_SOCKET"))?;
  let addr = match name.as_encoded_bytes().strip_prefix(b"@") {
    Some(bytes) => SocketAddr::from_abstract_name(bytes)?,
    None => SocketAddr::from_pathname(name)?,
  };
  UnixDatagram::unbound()?.send_to_addr(b"READY=1", &addr)?;
  Ok(())
}

fn serve() -> io::Result<()> {
  let linux = PathBuf::from(env::var_os("HOME").ok_or_else(|| io::Error::other("Missing HOME"))?)
    .join("dotfiles/linux");
  let (script, pipe) = match env::var("XDG_SESSION_TYPE").as_deref() {
    Ok("x11") => ("blurlock", Some(pipe()?)),
    Ok("wayland") => ("hyprlock", None),
    _ => return Err(io::Error::other("No supported graphical session")),
  };
  let mut cmd = Command::new(linux.join("scripts").join(script));
  cmd
    .env("QS_LOCK_BACKEND", "rust")
    .env_remove("XSS_SLEEP_LOCK_FD")
    .env_remove("NOTIFY_SOCKET");
  if let Some((reader, writer)) = &pipe {
    fcntl_setfd(reader, FdFlags::CLOEXEC)?;
    cmd.env("XSS_SLEEP_LOCK_FD", writer.as_raw_fd().to_string());
  }
  let mut locker = cmd.spawn()?;
  let reader = pipe.map(|(r, _)| r);
  let establish = || -> io::Result<()> {
    if !ready(&pidfd(locker.id())?, reader)? {
      return Err(io::Error::other(
        "Locker did not acknowledge readiness; refusing explicit sleep",
      ));
    }
    notify()
  };
  if let Err(error) = establish() {
    let _ = locker.kill();
    let _ = locker.wait();
    return Err(error);
  }
  // The unit must become inactive on unlock, even if DDC restoration stalls.
  // Only this process holds the write end; EOF and systemd TERM both restore.
  let _dim = Command::new("/proc/self/exe")
    .args(["session-lock", "dim"])
    .stdin(Stdio::piped())
    .env_remove("NOTIFY_SOCKET")
    .spawn();
  let _ = thread::Builder::new().spawn(move || {
    let _ = query::run(Command::new("u_music").arg("pause"), 1, None);
    let _ = query::run(
      Command::new("qs")
        .arg("-p")
        .arg(linux.join("config/quickshell/shell.qml"))
        .args(["ipc", "call", "notifications", "clearVisible"]),
      1,
      None,
    );
  });
  if locker.wait()?.success() {
    Ok(())
  } else {
    Err(io::Error::other("Locker failed"))
  }
}

pub fn run(mode: &OsStr) -> io::Result<()> {
  match mode.to_str() {
    Some("serve") => serve(),
    Some("client") => request(true),
    Some("ready") => request(false),
    Some("dim") => crate::brightness::dim(),
    Some("render") => widgets::render(false),
    Some("template") => widgets::render(true),
    Some("notifications") => notifications::update(),
    Some("widgets") => widgets::snapshot(false),
    Some("alerts") => widgets::snapshot(true),
    Some("media-toggle") => widgets::playback("play-pause"),
    Some("media-pause") => widgets::playback("pause"),
    Some("media-next") => widgets::playback("next"),
    Some("media-previous") => widgets::playback("previous"),
    Some("camera-activity") => crate::webcam::lock_activity(
      std::path::Path::new("/sys/class/video4linux"),
      std::path::Path::new("/proc"),
    ),
    Some("microphone-active") => {
      println!("{}", qs_backend::xsecurelock::microphone_active()?);
      Ok(())
    }
    Some(name) => widgets::status(name),
    _ => Err(io::Error::other("Invalid lock command")),
  }
}
