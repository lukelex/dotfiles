//! Isolate blocking server round trips. Only explicit pre-dispatch
//! unavailability permits the caller to use a different transport.
pub(super) mod wayland;
mod x11;

use super::{transfer, Result, IMAGES, MIB, TEXT, URI};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  env,
  io::{self, Read, Write},
  os::{
    fd::OwnedFd,
    unix::{net::UnixStream, process::CommandExt},
  },
  process::{Child, Command, Stdio},
  time::{Duration, Instant},
};

fn available(wayland: bool) -> bool {
  env::var_os(if wayland {
    "WAYLAND_DISPLAY"
  } else {
    "DISPLAY"
  })
  .is_some()
}

fn helper() -> Command {
  let mut cmd = Command::new("/proc/self/exe");
  cmd.env_remove("WAYLAND_SOCKET");
  cmd
}

// Reuse the executable, never the clipboard connection or offer. The mutation
// thread owns the socket; closing the worker also releases an idle receiver.
struct Receiver(Child, UnixStream);

impl Drop for Receiver {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

impl Receiver {
  fn start() -> io::Result<Self> {
    let (local, remote) = UnixStream::pair()?;
    let child = helper()
      .arg("receive")
      .stdin(OwnedFd::from(remote))
      .stdout(Stdio::null())
      .stderr(Stdio::null())
      .spawn()?;
    Ok(Self(child, local))
  }

  fn request(&mut self, budget: usize) -> Result<Option<Vec<u8>>> {
    let deadline = Instant::now() + Duration::from_secs(3);
    self.1.write_all(&budget.to_ne_bytes())?;
    let mut read = |mut buf: &mut [u8]| -> io::Result<()> {
      while !buf.is_empty() {
        self
          .1
          .set_read_timeout(Some(deadline.saturating_duration_since(Instant::now())))?;
        let n = self.1.read(buf)?;
        if n == 0 {
          return Err(io::ErrorKind::UnexpectedEof.into());
        }
        buf = &mut buf[n..];
      }
      Ok(())
    };
    let mut header = [0; 4];
    read(&mut header)?;
    let size = u32::from_ne_bytes(header) as usize;
    if size == 0 {
      return Ok(None);
    }
    if size > budget.min(32 * MIB) + 128 {
      return Err("oversized capture".into());
    }
    let mut data = vec![0; size];
    read(&mut data)?;
    Ok(Some(data))
  }
}

thread_local! {
  static RECEIVER: std::cell::RefCell<Option<Receiver>> = const { std::cell::RefCell::new(None) };
}

pub(super) fn capture(wayland: bool, budget: usize) -> Result<Option<(&'static str, Vec<u8>)>> {
  if !available(wayland) {
    return Ok(None);
  }
  let Some(mut data) = RECEIVER.with_borrow_mut(|slot| -> Result<_> {
    let mut receiver = match slot.take() {
      Some(receiver) => receiver,
      None => Receiver::start()?,
    };
    let result = receiver.request(budget)?;
    *slot = Some(receiver);
    Ok(result)
  })?
  else {
    return Ok(None);
  };
  let i = data.iter().position(|v| *v == 0).ok_or("missing target")?;
  let (target, mime) = transfer::choose(std::str::from_utf8(&data[..i])?).ok_or("ignored")?;
  data.drain(..=i);
  Ok(Some((mime, transfer::decode(target, data))))
}

pub(super) fn restore(wayland: bool, mime: &str, input: Stdio) -> Result<bool> {
  if !available(wayland) {
    return Ok(false);
  }
  let mut child = helper()
    .args(["own", mime])
    .process_group(0)
    .stdin(input)
    .stdout(Stdio::piped())
    .stderr(Stdio::null())
    .spawn()?;
  let mut pipe = child.stdout.take().unwrap();
  let mut reply = [0];
  if !matches!(
    poll(
      &mut [PollFd::new(&pipe, PollFlags::IN)],
      Some(&Duration::from_secs(4).try_into().unwrap())
    ),
    Ok(1)
  ) || pipe.read_exact(&mut reply).is_err()
  {
    let _ = child.kill();
    let _ = child.wait();
    return Err("owner did not confirm".into());
  }
  std::thread::spawn(move || {
    let _ = child.wait();
  });
  match reply[0] {
    1 => Ok(true),
    2 => Ok(false),
    _ => Err("invalid owner reply".into()),
  }
}

fn ready() -> Result<()> {
  io::stdout().write_all(&[1])?;
  io::stdout().flush()?;
  Ok(())
}

fn unavailable(mode: &str) -> Result<()> {
  match mode {
    "receive" => Ok(()),
    "own" => {
      io::stdout().write_all(&[2])?;
      Ok(())
    }
    _ => Err(
      Command::new("wl-paste")
        .args(["--watch", "sh", "-c", "printf '%s\\n' \"$CLIPBOARD_STATE\""])
        .exec()
        .into(),
    ),
  }
}

fn payload() -> Result<(String, Vec<u8>)> {
  let mime = env::args().nth(2).ok_or("missing mime")?;
  if !matches!(mime.as_str(), TEXT | URI) && !IMAGES.contains(&mime.as_str()) {
    return Err("invalid mime".into());
  }
  let mut bytes = Vec::new();
  io::stdin()
    .take(32 * MIB as u64 + 1)
    .read_to_end(&mut bytes)?;
  if bytes.len() > 32 * MIB {
    return Err("too large".into());
  }
  Ok((mime, bytes))
}

#[derive(Default)]
struct Request {
  budget: usize,
  target: &'static str,
  data: Vec<u8>,
}

impl Request {
  fn receive(
    &mut self,
    types: &str,
    read: impl FnOnce(&str, usize) -> Result<Vec<u8>>,
  ) -> Result<()> {
    let (target, mime) = transfer::choose(types).ok_or("ignored")?;
    let limit = transfer::limit(mime).min(self.budget);
    let bytes = read(target, limit)?;
    if bytes.len() > limit {
      return Err("too large".into());
    }
    self.target = target;
    self.data = bytes;
    Ok(())
  }
}

pub(super) fn run(mode: &str) -> Result<()> {
  let dispatch = if env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland") {
    wayland::run
  } else {
    x11::run
  };
  if mode != "receive" {
    return dispatch(mode, &mut Request::default());
  }
  // Only receivers have a parent deadline. Owners must survive worker exit.
  rustix::process::set_parent_process_death_signal(Some(rustix::process::Signal::KILL))?;
  let mut socket = UnixStream::from(rustix::io::dup(io::stdin())?);
  let mut header = [0; size_of::<usize>()];
  while socket.read_exact(&mut header).is_ok() {
    let mut request = Request {
      budget: usize::from_ne_bytes(header),
      ..Request::default()
    };
    // Empty success means unsupported. A lone NUL rejects this capture without fallback.
    match dispatch(mode, &mut request) {
      Err(_) => {
        socket.write_all(&1u32.to_ne_bytes())?;
        socket.write_all(&[0])?;
      }
      Ok(()) if request.target.is_empty() => socket.write_all(&0u32.to_ne_bytes())?,
      Ok(()) => {
        let size = request.target.len() + 1 + request.data.len();
        socket.write_all(&(size as u32).to_ne_bytes())?;
        write!(socket, "{}\0", request.target)?;
        socket.write_all(&request.data)?;
      }
    }
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn rejected_offers_never_request_data() {
    for types in ["image/png\napplication/x-1Password\n", "unknown\n"] {
      let mut request = Request::default();
      assert!(request
        .receive(types, |_, _| panic!("unexpected read"))
        .is_err());
    }
  }

  #[test]
  fn bounded_offers_preserve_bytes_and_reject_overflow() {
    let mut request = Request {
      budget: 4,
      ..Request::default()
    };
    request
      .receive("UTF8_STRING\nimage/png", |name, limit| {
        assert_eq!((name, limit), ("image/png", 4));
        Ok(vec![0, 255, 13, 10])
      })
      .unwrap();
    assert_eq!(request.data, [0, 255, 13, 10]);
    request.budget = 32 * MIB;
    assert!(request
      .receive("STRING", |_, limit| {
        assert_eq!(limit, MIB);
        Ok(vec![0; limit + 1])
      })
      .is_err());
    assert_eq!(transfer::decode("STRING", vec![0xe9, 10]), "é\n".as_bytes());
  }
}
