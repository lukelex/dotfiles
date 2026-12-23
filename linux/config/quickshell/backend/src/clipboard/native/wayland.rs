use super::{Result, TEXT};
use std::{
  fs::File,
  io::{self, Read, Write},
  os::fd::AsFd,
  sync::Arc,
  time::{Duration, Instant},
};
use wayland_client::{
  delegate_noop, event_created_child,
  globals::{registry_queue_init, GlobalListContents},
  protocol::{wl_registry, wl_seat::WlSeat},
  Connection, Dispatch, QueueHandle,
};
use wayland_protocols_wlr::data_control::v1::client::{
  zwlr_data_control_device_v1::{self as device, ZwlrDataControlDeviceV1 as Device},
  zwlr_data_control_manager_v1::ZwlrDataControlManagerV1 as Manager,
  zwlr_data_control_offer_v1::{self as offer, ZwlrDataControlOfferV1 as Offer},
  zwlr_data_control_source_v1::{self as source, ZwlrDataControlSourceV1 as Source},
};

#[derive(Default)]
struct State {
  changes: u64,
  watch: bool,
  finished: bool,
  pending: String,
  invalid: bool,
  types: String,
  selection: Option<Offer>,
  data: Arc<Vec<u8>>,
  targets: Vec<String>,
}

delegate_noop!(State: ignore Manager);
delegate_noop!(State: ignore WlSeat);
impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
  fn event(
    _: &mut Self,
    _: &wl_registry::WlRegistry,
    _: wl_registry::Event,
    _: &GlobalListContents,
    _: &Connection,
    _: &QueueHandle<Self>,
  ) {
  }
}

impl Dispatch<Offer, ()> for State {
  fn event(
    s: &mut Self,
    _: &Offer,
    e: offer::Event,
    _: &(),
    _: &Connection,
    _: &QueueHandle<Self>,
  ) {
    let offer::Event::Offer { mime_type } = e else {
      return;
    };
    if mime_type.contains(['\r', '\n']) || s.pending.len() + mime_type.len() + 1 > 16384 {
      s.invalid = true;
    } else {
      s.pending.push_str(&mime_type);
      s.pending.push('\n');
    }
  }
}

impl Dispatch<Device, ()> for State {
  event_created_child!(State, Device, [device::EVT_DATA_OFFER_OPCODE => (Offer, ())]);
  fn event(
    s: &mut Self,
    _: &Device,
    e: device::Event,
    _: &(),
    _: &Connection,
    _: &QueueHandle<Self>,
  ) {
    match e {
      device::Event::Selection { id } => {
        s.changes += 1;
        if let Some(old) = s.selection.take() {
          old.destroy();
        }
        s.selection = id;
        s.types = std::mem::take(&mut s.pending);
        if std::mem::take(&mut s.invalid) {
          s.types.clear();
        }
        if s.watch {
          println!(
            "{}",
            if s.selection.is_some() && super::transfer::choose(&s.types).is_some() {
              "data"
            } else {
              "clear"
            }
          );
        }
      }
      device::Event::Finished => s.finished = true,
      _ => {}
    }
  }
}

fn send(mut file: File, mut bytes: &[u8]) -> io::Result<()> {
  use rustix::{
    event::{poll, PollFd, PollFlags},
    fs::{fcntl_getfl, fcntl_setfl, OFlags},
  };
  fcntl_setfl(&file, fcntl_getfl(&file)? | OFlags::NONBLOCK)?;
  let deadline = Instant::now() + Duration::from_secs(4);
  while !bytes.is_empty() {
    let left = deadline.saturating_duration_since(Instant::now());
    if left.is_zero()
      || poll(
        &mut [PollFd::new(&file, PollFlags::OUT)],
        Some(&left.try_into().unwrap()),
      )? == 0
    {
      return Err(io::ErrorKind::TimedOut.into());
    }
    match file.write(bytes) {
      Ok(0) => return Err(io::ErrorKind::WriteZero.into()),
      Ok(n) => bytes = &bytes[n..],
      Err(e) if e.kind() == io::ErrorKind::WouldBlock => continue,
      Err(e) => return Err(e),
    }
  }
  Ok(())
}

impl Dispatch<Source, ()> for State {
  fn event(
    s: &mut Self,
    _: &Source,
    e: source::Event,
    _: &(),
    _: &Connection,
    _: &QueueHandle<Self>,
  ) {
    match e {
      source::Event::Cancelled => s.finished = true,
      source::Event::Send { mime_type, fd }
        if s.targets.contains(&mime_type) && Arc::strong_count(&s.data) <= 8 =>
      {
        // A stalled reader must not prevent cancellation or other pastes.
        let data = s.data.clone();
        std::thread::spawn(move || {
          let _ = send(File::from(fd), &data);
        });
      }
      _ => {}
    }
  }
}

pub(super) fn run(mode: &str, request: &mut super::Request) -> Result<()> {
  session(mode, request, None)
}

fn session(mode: &str, request: &mut super::Request, listener: Option<Listener>) -> Result<()> {
  if listener.is_some() && std::env::var_os("WAYLAND_SOCKET").is_some() {
    return Err("inherited display socket cannot be reopened".into());
  }
  let conn = Connection::connect_to_env()?;
  if let Some(listener) = &listener {
    let stop = listener.stop.upgrade().ok_or("paused")?;
    let socket = UnixStream::from(conn.as_fd().try_clone_to_owned()?);
    stop.0.set(socket).map_err(|_| "already connected")?;
  }
  let (globals, mut queue) = registry_queue_init::<State>(&conn)?;
  let q = queue.handle();
  let Ok(manager) = globals.bind::<Manager, _, _>(&q, 1..=1, ()) else {
    if listener.is_some() {
      return Err("unsupported".into());
    }
    return super::unavailable(mode);
  };
  let seats = globals.contents().with_list(|list| {
    list
      .iter()
      .filter(|g| g.interface == "wl_seat")
      .map(|g| g.name)
      .collect::<Vec<_>>()
  });
  let [name] = seats.as_slice() else {
    if listener.is_some() {
      return Err("ambiguous seat".into());
    }
    return super::unavailable(mode);
  };
  let seat = globals.registry().bind::<WlSeat, _, _>(*name, 1, &q, ());
  let device = manager.get_data_device(&seat, &q, ());
  let mut s = State {
    watch: mode == "watch",
    ..State::default()
  };
  queue.roundtrip(&mut s)?;
  if s.finished {
    return Err("device closed".into());
  }
  if let Some(listener) = listener {
    return listener.listen(&conn, &mut queue, &mut s);
  }
  if mode == "receive" {
    let offer = s.selection.ok_or("empty")?;
    return request.receive(&s.types, |target, limit| {
      let (r, w) = rustix::pipe::pipe()?;
      offer.receive(target.into(), w.as_fd());
      drop(w);
      conn.flush()?;
      let mut bytes = Vec::new();
      File::from(r)
        .take(limit as u64 + 1)
        .read_to_end(&mut bytes)?;
      Ok(bytes)
    });
  }
  if mode == "own" {
    let (mime, data) = super::payload()?;
    s.data = Arc::new(data);
    if mime == TEXT {
      s.targets
        .extend(["text/plain".into(), "UTF8_STRING".into()]);
    }
    s.targets.push(mime);
    let source = manager.create_data_source(&q, ());
    for target in &s.targets {
      source.offer(target.clone());
    }
    device.set_selection(Some(&source));
    queue.roundtrip(&mut s)?;
    if s.finished {
      return Err("owner cancelled".into());
    }
    super::ready()?;
  }
  while !s.finished {
    queue.blocking_dispatch(&mut s)?;
  }
  Ok(())
}

use super::super::{send as reply, transfer};
use rustix::event::{poll, PollFd, PollFlags};
use std::{os::unix::net::UnixStream, sync::Mutex};

// The history thread receives a read descriptor, never a second connection.
// Closing the cancellation socket interrupts even a stalled clipboard owner.
pub(in crate::clipboard) struct Incoming {
  pipe: File,
  cancel: UnixStream,
  target: &'static str,
  mime: &'static str,
}

impl Incoming {
  pub(in crate::clipboard) fn read(mut self, budget: usize) -> Result<(&'static str, Vec<u8>)> {
    let deadline = Instant::now() + Duration::from_secs(3);
    let limit = transfer::limit(self.mime).min(budget);
    let mut bytes = Vec::new();
    let mut buf = [0; 16384];
    loop {
      let mut fds = [
        PollFd::new(&self.pipe, PollFlags::IN),
        PollFd::new(&self.cancel, PollFlags::IN),
      ];
      let left = deadline.saturating_duration_since(Instant::now());
      if left.is_zero()
        || poll(&mut fds, Some(&left.try_into()?))? == 0
        || !fds[1].revents().is_empty()
      {
        return Err("cancelled".into());
      }
      let n = self.pipe.read(&mut buf)?;
      if n == 0 {
        return Ok((self.mime, transfer::decode(self.target, bytes)));
      }
      if bytes.len() + n > limit {
        return Err("oversized".into());
      }
      bytes.extend_from_slice(&buf[..n]);
    }
  }
}

struct Selection {
  serial: u64,
  offer: Offer,
  conn: Connection,
  types: String,
  cancel: Option<UnixStream>,
}

impl Drop for Selection {
  fn drop(&mut self) {
    self.offer.destroy();
  }
}

type Shared = Arc<Mutex<Option<Selection>>>;

// Interrupt both startup roundtrips and idle dispatch when history is paused.
struct Stop(std::sync::OnceLock<UnixStream>);

impl Drop for Stop {
  fn drop(&mut self) {
    if let Some(socket) = self.0.get() {
      let _ = socket.shutdown(std::net::Shutdown::Both);
    }
  }
}

struct Listener {
  stop: std::sync::Weak<Stop>,
  selection: Shared,
  subscription: u64,
}

pub(in crate::clipboard) struct Watch {
  _stop: Arc<Stop>,
  selection: Shared,
}

impl Watch {
  pub(in crate::clipboard) fn start(subscription: u64) -> io::Result<Self> {
    let stop = Arc::new(Stop(std::sync::OnceLock::new()));
    let selection = Shared::default();
    let listener = Listener {
      stop: Arc::downgrade(&stop),
      subscription,
      selection: selection.clone(),
    };
    std::thread::Builder::new()
      .name("clipboard-watch".into())
      .spawn(move || {
        let active = listener.stop.clone();
        if session("listen", &mut super::Request::default(), Some(listener)).is_err()
          && active.upgrade().is_some()
        {
          let _ = reply(serde_json::json!({"action":"watch","id":subscription,"fallback":true}));
        }
      })?;
    Ok(Self {
      _stop: stop,
      selection,
    })
  }

  pub(in crate::clipboard) fn capture(&self, serial: u64) -> Result<Incoming> {
    let mut slot = self.selection.lock().unwrap();
    let s = slot
      .as_mut()
      .filter(|s| s.serial == serial)
      .ok_or("expired")?;
    let (target, mime) = transfer::choose(&s.types).ok_or("ignored")?;
    let (r, w) = rustix::pipe::pipe_with(rustix::pipe::PipeFlags::CLOEXEC)?;
    let (cancel, peer) = UnixStream::pair()?;
    s.cancel = Some(peer);
    s.offer.receive(target.into(), w.as_fd());
    s.conn.flush()?;
    Ok(Incoming {
      pipe: r.into(),
      cancel,
      target,
      mime,
    })
  }
}

impl Listener {
  fn listen(
    self,
    conn: &Connection,
    queue: &mut wayland_client::EventQueue<State>,
    state: &mut State,
  ) -> Result<()> {
    // The initial roundtrip establishes a baseline, including after resume.
    let mut seen = state.changes;
    loop {
      queue.blocking_dispatch(state)?;
      if state.finished {
        return Err("device closed".into());
      }
      if seen != state.changes {
        seen = state.changes;
        let selection = if transfer::choose(&state.types).is_some() {
          state.selection.take().map(|offer| Selection {
            serial: seen,
            offer,
            conn: conn.clone(),
            types: std::mem::take(&mut state.types),
            cancel: None,
          })
        } else {
          None
        };
        let data = selection.is_some();
        *self.selection.lock().unwrap() = selection;
        reply(
          serde_json::json!({"action":"watch","id":self.subscription,"offer":seen,"data":data}),
        )?;
      }
      queue.flush()?;
    }
  }
}

impl Drop for Listener {
  fn drop(&mut self) {
    self.selection.lock().unwrap().take();
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  fn incoming() -> (Incoming, File, UnixStream) {
    let (r, w) = rustix::pipe::pipe().unwrap();
    let (cancel, peer) = UnixStream::pair().unwrap();
    (
      Incoming {
        pipe: r.into(),
        cancel,
        target: "UTF8_STRING",
        mime: TEXT,
      },
      w.into(),
      peer,
    )
  }

  #[test]
  fn replacement_cancels_stalled_owner() {
    let (input, mut writer, peer) = incoming();
    writer.write_all(b"partial").unwrap();
    drop(peer);
    let start = Instant::now();
    assert!(input.read(100).is_err());
    assert!(start.elapsed() < Duration::from_secs(1));
  }

  #[test]
  fn shared_offer_limit_and_exact_bytes() {
    for limit in [3, 4] {
      let (input, mut writer, _peer) = incoming();
      writer.write_all(b"ab\n\n").unwrap();
      drop(writer);
      let result = input.read(limit);
      if limit == 3 {
        assert!(result.is_err());
      } else {
        assert_eq!(result.unwrap().1, b"ab\n\n");
      }
    }
  }
}
