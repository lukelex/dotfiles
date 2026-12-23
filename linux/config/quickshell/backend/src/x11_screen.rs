//! Isolate blocking X11 setup and replies under the caller's existing deadline.
mod worker;
use std::{env, io, os::unix::net::UnixStream, process::Command};
pub use worker::worker;

pub fn apply(args: &[&str], seconds: u64, stop: Option<&UnixStream>) -> io::Result<()> {
  // A best-effort preceding command may have returned because the client left.
  if let Some(socket) = stop {
    use rustix::event::{poll, PollFd, PollFlags};
    let mut fds = [PollFd::new(socket, PollFlags::empty())];
    if poll(&mut fds, Some(&Default::default()))? != 0 {
      return Err(io::Error::new(
        io::ErrorKind::Interrupted,
        "Subscription closed",
      ));
    }
  }
  let worker = env::current_exe()?.with_file_name("qs-x11-screen");
  let mut cmd = if env::var_os("QS_USE_XSET").as_deref() == Some("1".as_ref()) {
    Command::new("xset")
  } else if worker.is_file() {
    Command::new(worker)
  } else {
    // Standalone builds of qs-backend also contain the worker.
    let mut cmd = Command::new("/proc/self/exe");
    cmd.arg("x11-screen");
    cmd
  };
  let out = crate::query::run(cmd.args(args), seconds, stop)?;
  if !out.status.success() {
    return Err(io::Error::other(format!(
      "X11 screen settings failed: {}",
      String::from_utf8_lossy(&out.stderr).trim()
    )));
  }
  Ok(())
}

#[test]
fn disconnected_client_stops_before_spawn() {
  let (socket, peer) = UnixStream::pair().unwrap();
  drop(peer);
  let error = apply(&["s", "off"], 1, Some(&socket)).unwrap_err();
  assert_eq!(error.kind(), io::ErrorKind::Interrupted);
}
