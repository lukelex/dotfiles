use crate::server::Output;
mod repeat;
pub use repeat::repeat;
use rustix::event::{poll, PollFd, PollFlags};
use serde_json::{json, Value};
use std::{
  collections::{BTreeSet, HashMap},
  io,
  os::fd::AsFd,
  time::{Duration, Instant},
};
use x11rb::{
  connection::Connection,
  protocol::{
    xinput::{
      ConnectionExt, DeviceType, EventMask, HierarchyInfo, XIChangePropertyAux, XIEventMask,
      XIGetPropertyItems,
    },
    xproto::{AtomEnum, ConnectionExt as _, PropMode},
    Event,
  },
};

type ResultX<T> = Result<T, Box<dyn std::error::Error>>;

fn inventory(conn: &impl Connection) -> ResultX<Value> {
  const PROPS: [&str; 8] = [
    "libinput Send Events Modes Available",
    "libinput Natural Scrolling Enabled",
    "libinput Tapping Enabled",
    "libinput Disable While Typing Enabled",
    "libinput Accel Speed",
    "libinput Accel Profiles Available",
    "libinput Accel Profile Enabled",
    "Device Node",
  ];
  // Intern only existing names; reconnects can introduce new libinput atoms.
  let requests = PROPS
    .iter()
    .map(|p| conn.intern_atom(true, p.as_bytes()))
    .collect::<Result<Vec<_>, _>>()?;
  let mut atoms = HashMap::new();
  for (name, req) in PROPS.into_iter().zip(requests) {
    atoms.insert(name, req.reply()?.atom);
  }
  let mut devices = Vec::new();
  let mut keys = BTreeSet::new();
  let infos = conn.xinput_xi_query_device(0u16)?.reply()?.infos;
  for pointer in infos
    .iter()
    .filter(|d| d.type_ == DeviceType::MASTER_POINTER)
  {
    for d in infos
      .iter()
      .filter(|d| d.type_ == DeviceType::SLAVE_POINTER && d.attachment == pointer.deviceid)
    {
      let Ok(reply) = conn.xinput_xi_list_properties(d.deviceid)?.reply() else {
        continue;
      };
      let has = |n: usize| reply.properties.contains(&atoms[PROPS[n]]);
      if !has(0) {
        continue;
      }
      let values = |n: usize| -> ResultX<Vec<u8>> {
        if !has(n) {
          return Ok(Vec::new());
        }
        let response = conn
          .xinput_xi_get_property(d.deviceid, false, atoms[PROPS[n]], 0, 0, 1024)?
          .reply()?;
        Ok(match response.items {
          XIGetPropertyItems::Data8(bytes) => bytes,
          _ => Vec::new(),
        })
      };
      let (Ok(profiles), Ok(node)) = (values(5), values(7)) else {
        continue;
      };
      let mut settings = json!({});
      for (index, key) in [
        (
          1,
          if has(2) {
            "touchpadNaturalScroll"
          } else {
            "naturalScroll"
          },
        ),
        (2, "tapToClick"),
        (3, "disableWhileTyping"),
        (4, "sensitivity"),
        (6, "acceleration"),
      ] {
        if has(index) && (index != 6 || profiles.starts_with(&[1, 1])) {
          settings[key] = json!(PROPS[index]);
          keys.insert(key);
        }
      }
      let node = if node.is_empty() {
        String::new()
      } else {
        format!(
          "\"{}\"",
          String::from_utf8_lossy(&node).trim_end_matches('\0')
        )
      };
      let prefix = if infos.iter().any(|other| {
        other.deviceid > pointer.deviceid
          && matches!(
            other.type_,
            DeviceType::MASTER_POINTER | DeviceType::MASTER_KEYBOARD
          )
      }) {
        "⎜   ↳ "
      } else {
        "↳ "
      };
      let name = format!("{prefix}{}", String::from_utf8_lossy(&d.name).trim_end());
      devices.push(json!({"id":d.deviceid.to_string(),"node":node,"name":name,"settings":settings,"profiles":profiles.len().max(1)}));
    }
  }
  Ok(json!({"devices":devices,"keys":keys,"error":""}))
}

pub fn snapshot() -> io::Result<Value> {
  let (conn, _) = x11rb::connect(None).map_err(io::Error::other)?;
  conn
    .xinput_xi_query_version(2, 0)
    .map_err(io::Error::other)?
    .reply()
    .map_err(io::Error::other)?;
  inventory(&conn).map_err(|e| io::Error::other(e.to_string()))
}

pub fn describe() -> io::Result<()> {
  println!("{}", snapshot()?);
  Ok(())
}

pub fn apply(input: &Value) -> ResultX<()> {
  if std::env::var("XDG_SESSION_TYPE").as_deref() != Ok("x11") {
    return Err("X11 input requires an X11 session".into());
  }
  let (conn, _) = x11rb::connect(None)?;
  conn.xinput_xi_query_version(2, 0)?.reply()?;
  let devices = inventory(&conn)?;
  for device in devices["devices"].as_array().unwrap() {
    let id = device["id"].as_str().unwrap().parse::<u16>()?;
    for (key, prop) in device["settings"].as_object().unwrap() {
      let atom = conn
        .intern_atom(true, prop.as_str().unwrap().as_bytes())?
        .reply()?
        .atom;
      let (kind, length, items) = match key.as_str() {
        "sensitivity" => {
          let float = conn.intern_atom(true, b"FLOAT")?.reply()?.atom;
          (
            float,
            1,
            XIChangePropertyAux::Data32(vec![(input[key].as_f64().unwrap() as f32).to_bits()]),
          )
        }
        "acceleration" => {
          let len = device["profiles"].as_u64().unwrap() as usize;
          let mut flags = vec![0; len];
          flags[usize::from(input[key] == "flat")] = 1;
          (
            AtomEnum::INTEGER.into(),
            len as u32,
            XIChangePropertyAux::Data8(flags),
          )
        }
        _ => (
          AtomEnum::INTEGER.into(),
          1,
          XIChangePropertyAux::Data8(vec![u8::from(input[key] == true)]),
        ),
      };
      conn
        .xinput_xi_change_property(id, PropMode::REPLACE, atom, kind, length, &items)?
        .check()?;
    }
  }
  Ok(())
}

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
  let mut due = Instant::now();
  let mut reconnected = false;
  loop {
    // The subscription reply can have buffered events before the first poll.
    while let Some(event) = conn.poll_for_event()? {
      if let Event::XinputHierarchy(event) = event {
        if pointer_changed(&event.infos) {
          if out.standalone() {
            println!("changed");
          } else {
            reconnected = true;
            due = Instant::now() + Duration::from_millis(250);
          }
        }
      }
    }
    if !out.standalone() && Instant::now() >= due {
      out.data(json!({"snapshot":inventory(&conn)?,"reconnected":reconnected}))?;
      reconnected = false;
      due = Instant::now() + Duration::from_secs(60);
      continue;
    }
    let mut fds = [
      PollFd::new(conn.stream(), PollFlags::IN),
      PollFd::new(control, PollFlags::empty()),
    ];
    let timeout = (!out.standalone()).then(|| {
      due
        .saturating_duration_since(Instant::now())
        .try_into()
        .unwrap()
    });
    if poll(&mut fds, timeout.as_ref())? == 0 {
      continue;
    }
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
