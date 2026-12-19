use super::{preference, snapshot, SETTINGS};
use dbus::{
  channel::{BusType, Channel},
  Message, MessageType,
};
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::inotify::{self, CreateFlags, ReadFlags, WatchFlags},
};
use std::{
  env,
  fs::File,
  io,
  mem::MaybeUninit,
  os::fd::BorrowedFd,
  path::PathBuf,
  time::{Duration, Instant},
};

fn subscribe() -> io::Result<Channel> {
  let mut bus = Channel::get_private(BusType::System).map_err(io::Error::other)?;
  bus.set_watch_enabled(true);
  for rule in [
    "type='signal',sender='org.freedesktop.UDisks2',interface='org.freedesktop.DBus.ObjectManager'",
    "type='signal',sender='org.freedesktop.UDisks2',interface='org.freedesktop.DBus.Properties',path_namespace='/org/freedesktop/UDisks2/block_devices'",
    "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.UDisks2'",
  ] {
    let msg = Message::new_method_call(
      "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch"
    ).unwrap().append1(rule);
    bus.send_with_reply_and_block(msg, Duration::from_secs(3)).map_err(io::Error::other)?;
  }
  Ok(bus)
}

pub fn stream(control: &impl std::os::fd::AsFd, out: crate::server::Output) -> io::Result<()> {
  // Subscribe before the first inventory so changes during lsblk aren't lost.
  let bus = subscribe()?;
  let mounts = File::open("/proc/self/mountinfo")?;
  let prefs = env::var_os("DOTFILES_PREFERENCES")
    .map(PathBuf::from)
    .unwrap_or_else(|| PathBuf::from(SETTINGS).join("preferences.json"));
  let notify = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
  let mask = WatchFlags::CLOSE_WRITE
    | WatchFlags::MOVED_TO
    | WatchFlags::MOVED_FROM
    | WatchFlags::DELETE
    | WatchFlags::CREATE;
  let config = inotify::add_watch(
    &notify,
    std::path::absolute(&prefs)?
      .parent()
      .ok_or_else(|| io::Error::other("Invalid preferences path"))?,
    mask,
  )?;
  let etc = inotify::add_watch(&notify, "/etc", mask)?;
  let mut last = None;
  let mut last_id = 0;
  let mut pending = Vec::new();
  let mut automount = None;
  let mut due = Some(Instant::now());
  loop {
    if due.is_some_and(|d| Instant::now() >= d) {
      let enabled = match automount {
        Some(v) => v,
        None => preference()?,
      };
      automount = Some(enabled);
      let state = snapshot(enabled, true)?;
      if last.as_ref() != Some(&state) {
        out.data(&state)?;
        last = Some(state);
      }
      due = None;
    }
    let watch = bus.watch();
    // SAFETY: bus owns this socket; it is not dispatched until after poll.
    let fd = unsafe { BorrowedFd::borrow_raw(watch.fd) };
    let mut fds = [
      PollFd::new(&fd, PollFlags::IN),
      PollFd::new(&mounts, PollFlags::PRI),
      PollFd::new(&notify, PollFlags::IN),
      PollFd::new(
        control,
        if out.standalone() {
          PollFlags::empty()
        } else {
          PollFlags::IN
        },
      ),
    ];
    let timeout = due.map(|d| {
      d.saturating_duration_since(Instant::now())
        .try_into()
        .unwrap()
    });
    poll(&mut fds, timeout.as_ref())?;
    if fds[3].revents().intersects(PollFlags::HUP | PollFlags::ERR) {
      return Ok(());
    }
    if fds[3].revents().contains(PollFlags::IN) {
      let mut buf = [0; 4096];
      let n = rustix::io::read(control, &mut buf[..])?;
      if n == 0 {
        return Ok(());
      }
      for byte in &buf[..n] {
        if *byte != b'\n' {
          if pending.len() >= 65536 {
            return Err(io::Error::other("Storage request too large"));
          }
          pending.push(*byte);
          continue;
        }
        let req = serde_json::from_slice(&pending)?;
        pending.clear();
        out.data(super::request(&req, &mut last_id))?;
        // Always deliver a fresh inventory after the result, even on failure.
        automount = None;
        last = None;
        due = Some(Instant::now());
      }
    }
    // Linux mountinfo reports POLLPRI/POLLERR on namespace changes, including NFS.
    let mut dirty = !fds[1].revents().is_empty();
    if !fds[0].revents().is_empty() {
      bus
        .read_write(Some(Duration::ZERO))
        .map_err(|_| io::Error::other("Storage bus disconnected"))?;
      while let Some(msg) = bus.pop_message() {
        if msg.msg_type() == MessageType::Signal
          && matches!(
            msg.member().as_deref(),
            Some(
              "InterfacesAdded" | "InterfacesRemoved" | "PropertiesChanged" | "NameOwnerChanged"
            )
          )
        {
          dirty = true;
        }
      }
    }
    if !fds[2].revents().is_empty() {
      let mut buf = [MaybeUninit::uninit(); 4096];
      let mut reader = inotify::Reader::new(&notify, &mut buf);
      loop {
        let event = match reader.next() {
          Ok(e) => e,
          Err(rustix::io::Errno::AGAIN) => break,
          Err(e) => return Err(e.into()),
        };
        let name = event.file_name().map(|n| n.to_bytes());
        if event.events().contains(ReadFlags::IGNORED) {
          return Err(io::Error::other("Storage configuration directory removed"));
        }
        if event.events().contains(ReadFlags::QUEUE_OVERFLOW)
          || (event.wd() == config && name == prefs.file_name().map(|p| p.as_encoded_bytes()))
        {
          automount = None;
          dirty = true;
        }
        if event.wd() == etc && name == Some(b"fstab") {
          dirty = true;
        }
      }
    }
    // Bound burst latency even if devices continue to arrive.
    if dirty && due.is_none() {
      due = Some(Instant::now() + Duration::from_millis(150));
    }
  }
}
