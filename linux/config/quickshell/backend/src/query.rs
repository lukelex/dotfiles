//! Bound CLI calls without a second `timeout` process. Closing a
//! subscription must also interrupt a slow command, even if it emits nothing.
use rustix::{
  event::{poll, PollFd, PollFlags},
  process::{kill_process_group, pidfd_open, Pid, PidfdFlags, Signal},
};
use std::{
  io::{self, Read},
  os::unix::{net::UnixStream, process::CommandExt},
  process::{Command, Output, Stdio},
  time::{Duration, Instant},
};

pub fn run(cmd: &mut Command, seconds: u64, stop: Option<&UnixStream>) -> io::Result<Output> {
  run_until(cmd, Instant::now() + Duration::from_secs(seconds), stop)
}

pub fn run_until(
  cmd: &mut Command,
  deadline: Instant,
  stop: Option<&UnixStream>,
) -> io::Result<Output> {
  collect_output(cmd, deadline, stop, Stdio::null())
}

/// Feed a small credential via a private pipe, never argv or a file. The
/// payload fits in one Linux PIPE_BUF write before the child is launched.
pub fn with_input(
  cmd: &mut Command,
  seconds: u64,
  input: &[u8],
  stop: Option<&UnixStream>,
) -> io::Result<Output> {
  if input.len() > 4096 {
    return Err(io::Error::other("Oversized query input"));
  }
  let (reader, writer) = rustix::pipe::pipe_with(rustix::pipe::PipeFlags::CLOEXEC)?;
  if rustix::io::write(&writer, input)? != input.len() {
    return Err(io::Error::other("Incomplete query input"));
  }
  drop(writer);
  collect_output(
    cmd,
    Instant::now() + Duration::from_secs(seconds),
    stop,
    reader.into(),
  )
}

pub fn collect_output(
  cmd: &mut Command,
  deadline: Instant,
  stop: Option<&UnixStream>,
  stdin: Stdio,
) -> io::Result<Output> {
  bounded_output(cmd, deadline, stop, stdin, 16 * 1024 * 1024)
}

pub fn bounded_output(
  cmd: &mut Command,
  deadline: Instant,
  stop: Option<&UnixStream>,
  stdin: Stdio,
  limit: usize,
) -> io::Result<Output> {
  if Instant::now() >= deadline {
    return Err(io::Error::new(io::ErrorKind::TimedOut, "Query timed out"));
  }
  let mut child = cmd
    .process_group(0)
    .stdin(stdin)
    .stdout(Stdio::piped())
    .stderr(Stdio::piped())
    .spawn()?;
  let pid = Pid::from_raw(child.id() as i32).unwrap();
  let mut collect = || -> io::Result<_> {
    let pidfd = pidfd_open(pid, PidfdFlags::empty())?;
    let mut stdout = child.stdout.take();
    let mut stderr = child.stderr.take();
    let mut data = [Vec::new(), Vec::new()];
    let mut buf = [0; 8192];
    loop {
      let mut fds = Vec::with_capacity(3);
      if let Some(control) = stop {
        fds.push(PollFd::new(control, PollFlags::empty()))
      }
      if let Some(pipe) = &stdout {
        fds.push(PollFd::new(pipe, PollFlags::IN))
      }
      if let Some(pipe) = &stderr {
        fds.push(PollFd::new(pipe, PollFlags::IN))
      }
      if stdout.is_none() && stderr.is_none() {
        fds.push(PollFd::new(&pidfd, PollFlags::IN))
      }
      let left = deadline.saturating_duration_since(Instant::now());
      if left.is_zero() || poll(&mut fds, Some(&left.try_into().unwrap()))? == 0 {
        return Err(io::Error::new(io::ErrorKind::TimedOut, "Query timed out"));
      }
      if stop.is_some() && !fds[0].revents().is_empty() {
        return Err(io::Error::new(
          io::ErrorKind::Interrupted,
          "Subscription closed",
        ));
      }
      if stdout.is_none() && stderr.is_none() {
        return Ok(data);
      }
      let mut ready = fds
        .iter()
        .skip(usize::from(stop.is_some()))
        .map(|fd| !fd.revents().is_empty());
      let read_out = stdout.is_some() && ready.next().unwrap();
      let read_err = stderr.is_some() && ready.next().unwrap();
      if read_out && append(stdout.as_mut().unwrap(), &mut data[0], &mut buf, limit)? == 0 {
        stdout = None
      }
      if read_err && append(stderr.as_mut().unwrap(), &mut data[1], &mut buf, limit)? == 0 {
        stderr = None
      }
    }
  };
  match collect() {
    Ok([stdout, stderr]) => Ok(Output {
      status: child.wait()?,
      stdout,
      stderr,
    }),
    Err(error) => {
      let _ = kill_process_group(pid, Signal::KILL);
      let _ = child.wait();
      Err(error)
    }
  }
}

fn append(
  pipe: &mut impl Read,
  data: &mut Vec<u8>,
  buf: &mut [u8],
  limit: usize,
) -> io::Result<usize> {
  let n = pipe.read(buf)?;
  if data.len() + n > limit {
    return Err(io::Error::other("Oversized command output"));
  }
  data.extend_from_slice(&buf[..n]);
  Ok(n)
}

#[test]
fn cancelled_or_expired_queries_release_the_worker() {
  let (control, peer) = UnixStream::pair().unwrap();
  drop(peer);
  let mut cmd = Command::new("sleep");
  cmd.arg("30");
  assert_eq!(
    run(&mut cmd, 5, Some(&control)).unwrap_err().kind(),
    io::ErrorKind::Interrupted
  );
  assert_eq!(
    run_until(&mut cmd, Instant::now() + Duration::from_millis(20), None)
      .unwrap_err()
      .kind(),
    io::ErrorKind::TimedOut
  );
}
