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
  let conn = Connection::connect_to_env()?;
  let (globals, mut queue) = registry_queue_init::<State>(&conn)?;
  let q = queue.handle();
  let Ok(manager) = globals.bind::<Manager, _, _>(&q, 1..=1, ()) else {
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
