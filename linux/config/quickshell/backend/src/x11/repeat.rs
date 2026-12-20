//! i3's repeat policy outlives the bar. Listen for XKB resets and atomic
//! preference replacements rather than starting Python and xset every 5s.
use super::ResultX;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{
    flock,
    inotify::{self, CreateFlags, ReadFlags, WatchFlags},
    FlockOperation,
  },
};
use std::{env, fs, mem::MaybeUninit, path::PathBuf, time::Duration};
use x11rb::{
  connection::{Connection, RequestConnection},
  protocol::xkb::{BoolCtrl, ConnectionExt, EventType, SetControlsRequest, ID},
};

pub fn repeat() -> ResultX<()> {
  if env::var("XDG_SESSION_TYPE").as_deref() != Ok("x11") {
    return Err("X11 session required".into());
  }
  let display = env::var("DISPLAY")?;
  let session = env::var("I3SOCK")
    .ok()
    .filter(|s| !s.is_empty())
    .unwrap_or(display);
  let key = session.replace(|c: char| !c.is_ascii_alphanumeric(), "_");
  let dir = env::var_os("XDG_RUNTIME_DIR")
    .or_else(|| env::var_os("XDG_CACHE_HOME"))
    .map(PathBuf::from)
    .unwrap_or(crate::settings::home()?.join(".cache"));
  fs::create_dir_all(&dir)?;
  let lock = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .open(dir.join(format!("dotfiles-keyboard-repeat-{key}.lock")))?;
  match flock(&lock, FlockOperation::NonBlockingLockExclusive) {
    Err(rustix::io::Errno::WOULDBLOCK) => return Ok(()),
    result => result?,
  }
  let path = std::path::absolute(crate::settings::file()?)?;
  let notify = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
  inotify::add_watch(
    &notify,
    path.parent().ok_or("Missing preferences directory")?,
    WatchFlags::MOVED_TO | WatchFlags::CLOSE_WRITE,
  )?;
  let (conn, _) = x11rb::connect(None)?;
  if !conn.xkb_use_extension(1, 0)?.reply()?.supported {
    return Err("XKB unavailable".into());
  }
  let device = ID::USE_CORE_KBD.into();
  conn
    .xkb_select_events(
      device,
      Default::default(),
      EventType::CONTROLS_NOTIFY | EventType::NEW_KEYBOARD_NOTIFY,
      Default::default(),
      Default::default(),
      &Default::default(),
    )?
    .check()?;
  let mut dirty = true;
  let mut buf = [MaybeUninit::uninit(); 4096];
  loop {
    while conn.poll_for_event()?.is_some() {
      dirty = true;
    }
    let mut reader = inotify::Reader::new(&notify, &mut buf);
    loop {
      match reader.next() {
        Ok(event) => {
          dirty |= event.events().contains(ReadFlags::QUEUE_OVERFLOW)
            || event.file_name().map(|n| n.to_bytes())
              == path.file_name().map(|n| n.as_encoded_bytes())
        }
        Err(rustix::io::Errno::AGAIN) => break,
        Err(e) => return Err(e.into()),
      }
    }
    if dirty {
      dirty = false;
      if let Ok(data) = crate::settings::load() {
        let input = &data["input"];
        let delay = input["repeatDelay"].as_u64().unwrap() as u16;
        let interval = 1000 / input["repeatRate"].as_u64().unwrap() as u16;
        let actual = conn.xkb_get_controls(device)?.reply()?;
        if (actual.repeat_delay, actual.repeat_interval) != (delay, interval) {
          conn
            .send_trait_request_without_reply(SetControlsRequest {
              device_spec: device,
              change_controls: u32::from(BoolCtrl::REPEAT_KEYS).into(),
              repeat_delay: delay,
              repeat_interval: interval,
              ..Default::default()
            })?
            .check()?;
        }
      }
      // get_controls may have read a subsequent event into x11rb.
      continue;
    }
    let mut fds = [
      PollFd::new(conn.stream(), PollFlags::IN),
      PollFd::new(&notify, PollFlags::IN),
    ];
    dirty = poll(&mut fds, Some(&Duration::from_secs(60).try_into()?))? == 0;
  }
}
