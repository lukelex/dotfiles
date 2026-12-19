use crate::server::Output;
use rustix::event::{poll, PollFd, PollFlags};
use std::{io, os::fd::AsFd};
use x11rb::{
  connection::Connection,
  protocol::{
    xinput::{ConnectionExt, DeviceType, EventMask, HierarchyInfo, XIEventMask},
    Event,
  },
};

fn pointer_changed(infos: &[HierarchyInfo]) -> bool {
  infos
    .iter()
    .any(|info| info.type_ == DeviceType::SLAVE_POINTER && u32::from(info.flags) != 0)
}

pub fn watch() -> Result<(), Box<dyn std::error::Error>> {
  stream(&io::stdout(), Output::default())
}

pub fn stream(control: &impl AsFd, out: Output) -> Result<(), Box<dyn std::error::Error>> {
  if std::env::var("XDG_SESSION_TYPE").as_deref() != Ok("x11") {
    return Err("X11 session required".into());
  }
  let (conn, screen) = x11rb::connect(None)?;
  if conn.xinput_xi_query_version(2, 0)?.reply()?.major_version < 2 {
    return Err("XInput 2 unavailable".into());
  }
  let mask = EventMask {
    deviceid: 0, // XIAllDevices
    mask: vec![XIEventMask::HIERARCHY],
  };
  conn
    .xinput_xi_select_events(conn.setup().roots[screen].root, &[mask])?
    .check()?;

  if !out.standalone() {
    out.data("ready")?;
  }
  loop {
    // The subscription reply can have buffered events before the first poll.
    while let Some(event) = conn.poll_for_event()? {
      if let Event::XinputHierarchy(event) = event {
        if pointer_changed(&event.infos) {
          if out.standalone() {
            println!("changed");
          } else {
            out.data("changed")?;
          }
        }
      }
    }
    let mut fds = [
      PollFd::new(conn.stream(), PollFlags::IN),
      PollFd::new(control, PollFlags::empty()),
    ];
    poll(&mut fds, None)?;
    // Exit when the shell's pipe closes even if no more devices change.
    if !fds[1].revents().is_empty() {
      return Ok(());
    }
    if !fds[0].revents().contains(PollFlags::IN) {
      return Err("X11 connection lost".into());
    }
  }
}

#[test]
fn only_changed_slave_pointers_trigger_refresh() {
  let keyboard = HierarchyInfo {
    type_: DeviceType::SLAVE_KEYBOARD,
    flags: 4u32.into(),
    ..Default::default()
  };
  let mut pointer = HierarchyInfo {
    type_: DeviceType::SLAVE_POINTER,
    ..Default::default()
  };
  assert!(!pointer_changed(&[keyboard, pointer]));
  for flag in [4u32, 8, 16, 32, 64, 128] {
    pointer.flags = flag.into();
    assert!(pointer_changed(&[keyboard, pointer]));
  }
}
