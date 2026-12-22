//! One private, synchronous connection per brightness panel or shortcut.
use super::{
  native::{Reply, Request},
  Calls,
};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  cell::{Cell, RefCell},
  io::{self, Read, Write},
  os::{fd::OwnedFd, unix::net::UnixStream},
  process::{Child, Command, Stdio},
  time::Instant,
};

#[derive(Default)]
pub(crate) struct Session {
  worker: RefCell<Option<Worker>>,
  uncached: Cell<bool>,
}

impl Session {
  pub fn seconds(&self, seconds: u64) -> Calls<'_> {
    Calls {
      session: Some(self),
      ..Calls::seconds(seconds)
    }
  }

  pub(super) fn reset(&self) {
    self.worker.borrow_mut().take();
  }

  pub(super) fn request(&self, calls: &Calls, request: &Request) -> io::Result<Reply> {
    if self.uncached.get() {
      return Ok(Reply::Uncached);
    }
    let mut slot = self.worker.borrow_mut();
    if slot.is_none() {
      *slot = Some(Worker::start(
        Command::new("/proc/self/exe").args(["brightness", "--ddc-worker"]),
      )?);
    }
    // Never replay a command on an ambiguous failure. The next refresh
    // must discover a fresh target before another write can be accepted.
    let result = slot.as_mut().unwrap().exchange(calls, request);
    if matches!(result, Ok(Reply::Uncached)) {
      self.uncached.set(true);
    }
    if matches!(
      result,
      Err(_) | Ok(Reply::Changed | Reply::WriteFailed | Reply::Uncached)
    ) {
      slot.take();
    }
    result
  }
}

struct Worker {
  child: Option<Child>,
  socket: UnixStream,
}

impl Drop for Worker {
  fn drop(&mut self) {
    let Some(mut child) = self.child.take() else {
      return;
    };
    let _ = child.kill();
    // A driver stuck in uninterruptible I/O may not honor SIGKILL promptly.
    if !matches!(child.try_wait(), Ok(Some(_))) {
      std::thread::spawn(move || {
        let _ = child.wait();
      });
    }
  }
}

impl Worker {
  fn start(cmd: &mut Command) -> io::Result<Self> {
    let (socket, peer) = UnixStream::pair()?;
    socket.set_nonblocking(true)?;
    let child = cmd
      .stdin(OwnedFd::from(peer))
      .stdout(Stdio::null())
      .stderr(Stdio::null())
      .spawn()?;
    Ok(Self {
      child: Some(child),
      socket,
    })
  }

  fn exchange(&mut self, calls: &Calls, request: &Request) -> io::Result<Reply> {
    let mut bytes = serde_json::to_vec(request)?;
    bytes.push(b'\n');
    let mut sent = 0;
    let mut reply = Vec::new();
    loop {
      let writing = sent < bytes.len();
      let mut fds = vec![PollFd::new(
        &self.socket,
        if writing {
          PollFlags::OUT
        } else {
          PollFlags::IN
        },
      )];
      if let Some(stop) = calls.stop {
        fds.push(PollFd::new(stop, PollFlags::empty()));
      }
      let left = calls.end.saturating_duration_since(Instant::now());
      if left.is_zero() || poll(&mut fds, Some(&left.try_into().unwrap()))? == 0 {
        return Err(io::ErrorKind::TimedOut.into());
      }
      if fds.get(1).is_some_and(|fd| !fd.revents().is_empty()) {
        return Err(io::ErrorKind::Interrupted.into());
      }
      if writing {
        let n = self.socket.write(&bytes[sent..])?;
        if n == 0 {
          return Err(io::ErrorKind::WriteZero.into());
        }
        sent += n;
      } else {
        let mut chunk = [0; 4096];
        let n = self.socket.read(&mut chunk)?;
        if n == 0 {
          return Err(io::ErrorKind::UnexpectedEof.into());
        }
        reply.extend_from_slice(&chunk[..n]);
        if reply.len() > 65536 {
          return Err(io::ErrorKind::InvalidData.into());
        }
        if reply.ends_with(b"\n") {
          return Ok(serde_json::from_slice(&reply)?);
        }
      }
    }
  }
}

#[test]
fn stalled_worker_is_discarded_and_stop_interrupts_reads() {
  use std::time::Duration;
  for cancelled in [false, true] {
    let (stop, peer) = UnixStream::pair().unwrap();
    let session = Session::default();
    let worker = Worker::start(Command::new("sleep").arg("10")).unwrap();
    *session.worker.borrow_mut() = Some(worker);
    if cancelled {
      drop(peer);
    }
    let calls = Calls {
      end: Instant::now() + Duration::from_millis(100),
      stop: Some(&stop),
      session: Some(&session),
    };
    let error = session
      .request(&calls, &Request::Discover(false))
      .err()
      .unwrap();
    assert_eq!(
      error.kind(),
      if cancelled {
        io::ErrorKind::Interrupted
      } else {
        io::ErrorKind::TimedOut
      }
    );
    assert!(session.worker.borrow().is_none());
  }
}
