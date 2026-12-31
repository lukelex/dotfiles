//! Concurrent password and fingerprint PAM conversations. The renderer
//! receives presentation states and never authorizes an unlock.
mod history;
mod sleep;
use std::{
  io::{self, Read, Write},
  os::fd::{AsFd, AsRawFd},
  process::{Child, Command, Stdio},
  time::{Duration, Instant},
};

struct Helper(Child);

impl Drop for Helper {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

#[derive(PartialEq, Debug)]
enum Action {
  Clear,
  Ignore,
  Edit,
  Cancel,
  Submit,
}

fn edit(input: &mut [u8], len: &mut usize, byte: u8) -> Action {
  match byte {
    27 if *len == 0 => return Action::Ignore,
    27 => {
      // SAFETY: the entire password buffer is exclusively borrowed here.
      unsafe { libc::explicit_bzero(input.as_mut_ptr().cast(), input.len()) };
      *len = 0;
      return Action::Clear;
    }
    0 => return Action::Cancel,
    b'\n' | b'\r' if *len > 0 => return Action::Submit,
    8 | 127 => {
      while *len > 0 {
        *len -= 1;
        if input[*len] & 0xc0 != 0x80 {
          break;
        }
      }
    }
    21 => *len = 0,
    0..=31 => (),
    _ if *len == input.len() => return Action::Cancel,
    _ => {
      input[*len] = byte;
      *len += 1;
    }
  }
  Action::Edit
}

// XSecureLock helpers/authproto.h: type, space, decimal length, LF, payload, LF.
fn packet(mut source: impl Read) -> io::Result<Option<u8>> {
  let invalid = || io::Error::from(io::ErrorKind::InvalidData);
  let mut kind = [0];
  if source.read(&mut kind)? == 0 {
    return Ok(None);
  }
  let mut byte = [0];
  source.read_exact(&mut byte)?;
  if byte[0] != b' ' {
    return Err(invalid());
  }
  let mut size = 0;
  for i in 0..6 {
    source.read_exact(&mut byte)?;
    match byte[0] {
      b'\n' if i > 0 && size <= 4096 => {
        let mut body = [0; 4097];
        source.read_exact(&mut body[..=size])?;
        if body[size] != b'\n' {
          return Err(invalid());
        }
        return Ok(Some(kind[0]));
      }
      n @ b'0'..=b'9' => size = size * 10 + usize::from(n - b'0'),
      _ => return Err(invalid()),
    }
  }
  Err(invalid())
}

struct Secret([u8; 512]);

impl Secret {
  fn clear(&mut self) {
    // SAFETY: the allocation is live and exclusively borrowed here.
    unsafe { libc::explicit_bzero(self.0.as_mut_ptr().cast(), self.0.len()) };
  }
}

impl Drop for Secret {
  fn drop(&mut self) {
    self.clear();
    // SAFETY: the allocation is still live and exclusively owned here.
    unsafe {
      libc::munlock(self.0.as_ptr().cast(), self.0.len());
    }
  }
}

// Send a bounded display count, never password bytes or byte lengths.
fn mask(input: &[u8]) -> u8 {
  0x80 + input.iter().filter(|&&b| b & 0xc0 != 0x80).take(16).count() as u8
}

fn hide(view: &mut Child) {
  if view.stdin.as_mut().unwrap().write_all(b"H").is_ok() {
    // Don't destroy the Qt surface until the parent is off screen.
    acknowledged(view, b'H', 800);
  }
}

fn acknowledged(view: &mut Child, expected: u8, timeout: i32) -> bool {
  let pipe = view.stdout.as_mut().unwrap();
  let mut fd = libc::pollfd {
    fd: pipe.as_raw_fd(),
    events: libc::POLLIN,
    revents: 0,
  };
  let mut ack = [0];
  // SAFETY: pipe owns this descriptor until the read completes.
  (unsafe { libc::poll(&mut fd, 1, timeout) }) == 1
    && pipe.read_exact(&mut ack).is_ok()
    && ack == [expected]
}

enum Response {
  Cancelled,
  Submitted,
  Fingerprint,
}

fn fingerprint() -> Option<Helper> {
  use std::os::unix::process::CommandExt;
  let program = std::env::current_exe()
    .ok()?
    .with_file_name("qs-fingerprint");
  let policy = program.with_file_name("lock-pam");
  if !policy.join("qs-fingerprint").is_file() {
    return None;
  }
  let mut command = Command::new(program);
  let parent = std::process::id();
  // A scanner waiting for a touch may never write to the closed prompt pipe.
  // SAFETY: only raw Linux calls and allocation-free errors between fork and exec.
  unsafe {
    command.pre_exec(move || {
      rustix::process::set_parent_process_death_signal(Some(rustix::process::Signal::KILL))?;
      // Death before installing the signal is not reported retroactively.
      if libc::getppid() as u32 != parent {
        return Err(io::Error::from_raw_os_error(libc::ESRCH));
      }
      Ok(())
    });
  }
  command
    .arg(policy)
    .stdin(Stdio::null())
    .stdout(Stdio::piped())
    .spawn()
    .ok()
    .map(Helper)
}

// The root-owned unit checks the daemon's own journal before restarting it.
// Never wait for systemd or prompt for privileges in the password path.
fn request_recovery() -> Option<Helper> {
  Command::new("/usr/bin/systemctl")
    .args([
      "--no-ask-password",
      "--no-block",
      "start",
      "dotfiles-fprint-recovery.service",
    ])
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .spawn()
    .ok()
    .map(Helper)
}

fn retry_delay(code: Option<i32>, failures: usize) -> Option<Duration> {
  if code != Some(2) {
    return None;
  }
  [350, 1000, 2000, 4000]
    .get(failures)
    .copied()
    .map(Duration::from_millis)
}

fn respond(
  mut pam: impl Write,
  view: &mut Child,
  retry: bool,
  power: &mut Option<&'static str>,
) -> io::Result<Response> {
  *power = None;
  let pid = rustix::process::Pid::from_raw(view.id() as i32).ok_or(io::ErrorKind::InvalidData)?;
  let watcher = rustix::process::pidfd_open(pid, rustix::process::PidfdFlags::empty())?;
  let mut secret = Box::new(Secret([0; 512]));
  // SAFETY: stable boxed allocation until Drop.
  if unsafe { libc::mlock(secret.0.as_ptr().cast(), secret.0.len()) } != 0 {
    return Err(io::Error::last_os_error());
  }
  let mut len = 0;
  let mut input = std::fs::File::from(io::stdin().as_fd().try_clone_to_owned()?);
  let mut history = history::History::default();
  let mut sleep = sleep::Sleep::subscribe().ok();
  if sleep.is_none() {
    history.event("sleep_watch_unavailable");
  }
  let mut suspended = false;
  let mut start = true;
  let mut reader: Option<Helper> = None;
  let mut failures = 0;
  let mut retry_at = None;
  let mut recovery: Option<Helper> = None;
  let mut prompted = false;
  if retry {
    view.stdin.as_mut().unwrap().write_all(b"E")?;
  }
  let mut editing = false;
  let idle = Duration::from_secs(15);
  let mut deadline = Some(Instant::now() + idle);
  loop {
    // Drain queued transitions before starting a scan or accepting a match.
    if let Some(watch) = &mut sleep {
      match watch.next() {
        Ok(Some(true)) => {
          suspended = true;
          *power = None;
          retry_at = None;
          failures = 0;
          drop(reader.take());
          prompted = false;
          secret.clear();
          len = 0;
          editing = false;
          deadline = None;
          watch.released();
          history.finish("interrupted");
          history.event("suspended");
          view.stdin.as_mut().unwrap().write_all(b"DI")?;
          continue;
        }
        Ok(Some(false)) => {
          history.begin("resuming");
          watch.resume();
          suspended = false;
          start = true;
          continue;
        }
        Err(()) => {
          history.event("sleep_watch_lost");
          sleep = None;
          suspended = false;
          start = reader.is_none();
        }
        Ok(None) => (),
      }
    }
    if retry_at.is_some_and(|when| Instant::now() >= when) {
      start = true;
    }
    if start && !suspended && power.is_none() {
      if let Some(mut request) = recovery.take() {
        history.event(match request.0.try_wait() {
          Ok(Some(status)) if status.success() => "service_request_accepted",
          Ok(None) => "service_request_timeout",
          _ => "service_request_failed",
        });
      }
      if retry_at.take().is_some() {
        history.retry();
      }
      reader = fingerprint();
      if reader.is_none() {
        view.stdin.as_mut().unwrap().write_all(b"Z")?;
        history.begin("helper_unavailable");
        history.finish("failed");
      }
      prompted = false;
      start = false;
      deadline.get_or_insert_with(|| Instant::now() + idle);
    }
    // Expire keyboard input independently of scanner events and ignored keys.
    if deadline.is_some_and(|end| Instant::now() >= end) {
      if !suspended && retry_at.is_none() && (reader.is_none() || !prompted) {
        drop(secret);
        hide(view);
        return Ok(Response::Cancelled);
      }
      secret.clear();
      len = 0;
      editing = false;
      deadline = None;
      view.stdin.as_mut().unwrap().write_all(b"I")?;
    }
    let scan = reader
      .as_ref()
      .and_then(|r| r.0.stdout.as_ref())
      .map_or(-1, AsRawFd::as_raw_fd);
    let bus = sleep.as_ref().map_or(-1, sleep::Sleep::fd);
    let mut fds = [input.as_raw_fd(), watcher.as_raw_fd(), scan, bus].map(|fd| libc::pollfd {
      fd,
      events: libc::POLLIN,
      revents: 0,
    });
    let timeout = deadline
      .into_iter()
      .chain(retry_at)
      .min()
      .map_or(-1, |end| {
        end.saturating_duration_since(Instant::now()).as_millis() as i32 + 1
      });
    // SAFETY: all descriptors remain live until poll returns; -1 disables scanning.
    let events = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as _, timeout) };
    if events == 0 || (events > 0 && fds[3].revents != 0) {
      continue;
    }
    if events < 0 || fds[1].revents != 0 || fds[0].revents & !libc::POLLIN != 0 {
      return Ok(Response::Cancelled);
    }
    // Prefer keyboard input when both become ready.
    if fds[0].revents == 0 {
      let Some(mut worker) = reader.take() else {
        continue;
      };
      let mut event = [0];
      match worker.0.stdout.as_mut().unwrap().read(&mut event) {
        Ok(1) if matches!(event[0], b'F' | b'N') => {
          if event[0] == b'F' {
            history.finish("ready");
          }
          prompted |= event[0] == b'F';
          view.stdin.as_mut().unwrap().write_all(&event)?;
          reader = Some(worker);
        }
        Ok(0) => {
          let code = worker.0.wait().ok().and_then(|status| status.code());
          if !prompted || code != Some(0) {
            // Fixed presentation codes only; never relay PAM text or infer
            // an account lockout from a failed fingerprint conversation.
            let hint = match code {
              Some(2) if retry_delay(code, failures).is_some() => b'R',
              Some(2) | None => b'Z',
              _ => b'K',
            };
            view.stdin.as_mut().unwrap().write_all(&[hint])?;
            if code == Some(2) {
              history.begin("unavailable");
            } else if code.is_none() || code == Some(0) {
              history.begin("helper_error");
            }
            if let Some(delay) = retry_delay(code, failures) {
              failures += 1;
              if failures == 3 {
                recovery = request_recovery();
                history.event(if recovery.is_some() {
                  "service_requested"
                } else {
                  "service_request_failed"
                });
              }
              retry_at = Some(Instant::now() + delay);
            } else {
              history.finish(if code == Some(2) { "exhausted" } else { "failed" });
            }
            deadline.get_or_insert_with(|| Instant::now() + idle);
            continue;
          }
          drop(secret);
          if view.try_wait()?.is_some() {
            return Ok(Response::Cancelled);
          }
          view.stdin.as_mut().unwrap().write_all(b"M")?;
          std::thread::sleep(Duration::from_millis(250));
          return Ok(if view.try_wait()?.is_none() {
            Response::Fingerprint
          } else {
            Response::Cancelled
          });
        }
        _ => {
          history.begin("helper_io_error");
          history.finish("failed");
          view.stdin.as_mut().unwrap().write_all(b"D")?;
          deadline.get_or_insert_with(|| Instant::now() + idle);
        }
      }
      continue;
    }
    let mut byte = [0];
    input.read_exact(&mut byte)?;
    if !suspended && len > 0 && matches!(byte[0], 16 | 18) && power.is_none() {
      // Ctrl+P / Ctrl+R. A scan must never authorize a power request.
      drop(reader.take());
      retry_at = None;
      prompted = false;
      *power = Some(if byte[0] == 16 { "poweroff" } else { "reboot" });
      let notice = if byte[0] == 16 { b"DS" } else { b"DB" };
      view.stdin.as_mut().unwrap().write_all(notice)?;
      deadline = Some(Instant::now() + idle);
      continue;
    }
    if power.is_some() && !matches!(byte[0], b'\r' | b'\n') {
      // SAFETY: discard any additional input along with the password.
      unsafe { libc::explicit_bzero(byte.as_mut_ptr().cast(), 1) };
      drop(secret);
      hide(view);
      return Ok(Response::Cancelled);
    }
    // A scan can expire while the password prompt is still open.
    if len == 0 && matches!(byte[0], b'\r' | b'\n') && reader.is_none() && retry_at.is_none() {
      start = true;
    }
    let previous = len;
    // Drain the input pipe during logind's sleep transition without
    // carrying queued keystrokes into the next authentication attempt.
    let action = if suspended {
      Action::Ignore
    } else {
      edit(&mut secret.0, &mut len, byte[0])
    };
    // SAFETY: clear the temporary input byte even on cancellation.
    unsafe { libc::explicit_bzero(byte.as_mut_ptr().cast(), 1) };
    match action {
      Action::Ignore => continue,
      Action::Clear => view.stdin.as_mut().unwrap().write_all(&[mask(&[])])?,
      Action::Cancel => {
        drop(secret);
        hide(view);
        return Ok(Response::Cancelled);
      }
      Action::Edit => {
        deadline = Some(Instant::now() + idle);
        if !editing {
          view.stdin.as_mut().unwrap().write_all(b"P")?;
          editing = true;
        }
        if len < previous || (len > previous && secret.0[previous] & 0xc0 != 0x80) {
          view
            .stdin
            .as_mut()
            .unwrap()
            .write_all(&[mask(&secret.0[..len])])?;
        }
      }
      Action::Submit => {
        view.stdin.as_mut().unwrap().write_all(b"V")?;
        writeln!(pam, "p {len}")?;
        pam.write_all(&secret.0[..len])?;
        pam.write_all(b"\n")?;
        return Ok(Response::Submitted);
      }
    }
  }
}

pub fn authenticate() -> io::Result<bool> {
  // XSecureLock starts helpers in its own libexec directory. Preserve the
  // original input pipe for the stock prompt until the Qt view is ready.
  use std::os::unix::process::CommandExt;
  let fallback = || Err(Command::new("./auth_x11").exec());
  let saver = std::env::current_exe()?.with_file_name("saver_qs");
  let Ok(child) = Command::new(saver)
    .arg("--prompt")
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
  else {
    return fallback();
  };
  let mut renderer = Helper(child);
  if !acknowledged(&mut renderer.0, b'R', 2500) {
    drop(renderer);
    return fallback();
  }
  let mut retry = false;
  loop {
    match attempt(&mut renderer.0, retry)? {
      Attempt::Power(action) => {
        let result = Command::new("/usr/bin/systemctl")
          .args(["--no-ask-password", "--no-block", action])
          .stdin(Stdio::null())
          .status();
        let ok = result.is_ok_and(|status| status.success());
        let notice = if ok { b"Y" } else { b"X" };
        renderer.0.stdin.as_mut().unwrap().write_all(notice)?;
        std::thread::sleep(Duration::from_secs(2));
        return Ok(false);
      }
      Attempt::Cancelled => return Ok(false),
      Attempt::Accepted => {
        // Allow the 180 ms exit transition one extra frame. Never depend on
        // a renderer response to finish an already authenticated unlock.
        if renderer.0.stdin.as_mut().unwrap().write_all(b"U").is_ok() {
          std::thread::sleep(Duration::from_millis(210));
        }
        return Ok(true);
      }
      Attempt::Rejected => retry = true,
    }
  }
}

enum Attempt {
  Power(&'static str),
  Cancelled,
  Accepted,
  Rejected,
}

fn attempt(view: &mut Child, retry: bool) -> io::Result<Attempt> {
  let mut pam = Helper(
    Command::new("./authproto_pam")
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .spawn()?,
  );
  let mut submitted = false;
  let mut power = None;
  while let Some(kind) = packet(pam.0.stdout.as_mut().unwrap())? {
    match kind {
      // authproto_pam can request another password before exiting. Keep the
      // renderer mapped, but allocate a fresh cleared input for each prompt.
      b'P' => match respond(
        pam.0.stdin.as_mut().unwrap(),
        view,
        submitted || retry,
        &mut power,
      )? {
        Response::Cancelled => return Ok(Attempt::Cancelled),
        Response::Fingerprint => return Ok(Attempt::Accepted),
        Response::Submitted => submitted = true,
      },
      b'i' => (),
      b'e' if submitted => view.stdin.as_mut().unwrap().write_all(b"E")?,
      _ => return Ok(Attempt::Cancelled),
    }
  }
  if !submitted || view.try_wait()?.is_some() {
    return Ok(Attempt::Cancelled);
  }
  let status = pam.0.wait()?;
  if !status.success() {
    return Ok(Attempt::Rejected);
  }
  Ok(if view.try_wait()?.is_none() {
    power.map_or(Attempt::Accepted, Attempt::Power)
  } else {
    Attempt::Cancelled
  })
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn only_retry_unavailability_with_a_finite_budget() {
    for code in [Some(0), Some(1), None] {
      assert_eq!(retry_delay(code, 0), None);
    }
    assert_eq!(retry_delay(Some(2), 0), Some(Duration::from_millis(350)));
    assert_eq!(retry_delay(Some(2), 4), None);
  }

  #[test]
  fn framing() {
    assert_eq!(packet(&b"P 3\nabc\n"[..]).unwrap(), Some(b'P'));
    for bad in ["P 1\n", "P 0\nx", "P 99999\n", "P \n\n", "P -1\n"] {
      assert!(packet(bad.as_bytes()).is_err());
    }
  }

  #[test]
  fn mask_counts_characters_and_caps_length() {
    assert_eq!(mask(b""), 0x80);
    assert_eq!(mask("aé🙂".as_bytes()), 0x83);
    assert_eq!(mask(&[b'x'; 512]), 0x90);
  }

  #[test]
  fn editing() {
    let mut buf = [0; 3];
    let mut len = 0;
    for b in "aé".bytes().chain([127]) {
      assert_eq!(edit(&mut buf, &mut len, b), Action::Edit);
    }
    assert_eq!(&buf[..len], b"a");
    assert_eq!(edit(&mut buf, &mut len, 13), Action::Submit);
    assert_eq!(edit(&mut buf, &mut len, 27), Action::Clear);
    assert_eq!(len, 0);
    assert_eq!(buf, [0; 3]);
    assert_eq!(edit(&mut buf, &mut len, 27), Action::Ignore);
  }
}
pub fn microphone_active() -> std::io::Result<bool> {
  let output = crate::query::run(
    std::process::Command::new("pactl").args(["-f", "json", "list", "sources"]),
    2,
    None,
  )?;
  Ok(output.status.success() && recording(&serde_json::from_slice(&output.stdout)?))
}

fn recording(sources: &serde_json::Value) -> bool {
  sources.as_array().is_some_and(|items| {
    items.iter().any(|source| {
      source["state"] == "RUNNING"
        && source["properties"]["device.class"] != "monitor"
        && source["name"].as_str().is_some_and(|name| !name.ends_with(".monitor"))
    })
  })
}

#[test]
fn recording_ignores_speaker_monitors() {
  use serde_json::json;
  assert!(!recording(&json!([
    {"name":"speaker.monitor","state":"RUNNING"},
    {"name":"loop","state":"RUNNING","properties":{"device.class":"monitor"}},
    {"name":"input","state":"SUSPENDED"}
  ])));
  assert!(recording(&json!([{"name":"input","state":"RUNNING"}])));
}
