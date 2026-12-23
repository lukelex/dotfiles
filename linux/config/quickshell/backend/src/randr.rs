//! One read per connection: never borrow the session watcher's event stream.
use std::{sync::mpsc, time::Instant};
use x11rb::{
  connection::Connection,
  protocol::{
    randr::{self, ConnectionExt, ModeFlag, ModeInfo, SetConfig},
    xproto::{AtomEnum, ConnectionExt as _},
  },
  rust_connection::RustConnection,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

#[derive(Default)]
pub struct Output {
  pub name: String,
  pub primary: bool,
  pub geometry: Option<(u32, u32, i16, i16)>,
  pub modes: Vec<(String, f64)>,
  pub current: Option<(String, f64)>,
  pub edid: Vec<u8>,
  pub clock: Option<f64>,
  pub properties: Vec<(&'static str, String)>,
}

pub enum Read {
  Screens,
  Modes,
  Inventory,
  Details(String),
}

pub fn query(read: Read) -> Option<Vec<Output>> {
  outputs(read, Instant::now() + std::time::Duration::from_secs(2))
}

pub fn outputs(read: Read, end: Instant) -> Option<Vec<Output>> {
  std::env::var_os("DISPLAY").filter(|s| !s.is_empty())?;
  // Both setup and reply() can block. Keep the caller's original deadline,
  // including when the X server stalls during lock preparation.
  let (tx, rx) = mpsc::channel();
  std::thread::Builder::new()
    .spawn(move || {
      let _ = tx.send(snapshot(read));
    })
    .ok()?;
  rx.recv_timeout(end.checked_duration_since(Instant::now())?)
    .ok()?
    .ok()
}

fn rate(mode: &ModeInfo) -> f64 {
  let mut lines = f64::from(mode.vtotal);
  if mode.mode_flags.contains(ModeFlag::DOUBLE_SCAN) {
    lines *= 2.;
  }
  if mode.mode_flags.contains(ModeFlag::INTERLACE) {
    lines /= 2.;
  }
  if lines == 0. || mode.htotal == 0 {
    return 0.;
  }
  let hz = f64::from(mode.dot_clock) / (f64::from(mode.htotal) * lines);
  (hz * 100.).round_ties_even() / 100.
}

fn property(conn: &RustConnection, id: u32, name: &[u8]) -> Result<Option<String>> {
  let atom = conn.intern_atom(true, name)?.reply()?.atom;
  if atom == 0 {
    return Ok(None);
  }
  let value = conn
    .randr_get_output_property(id, atom, AtomEnum::ANY, 0, 1, false, false)?
    .reply()?;
  if value.format != 32 || value.num_items != 1 || value.bytes_after != 0 {
    return Ok(None);
  }
  let word = u32::from_ne_bytes(
    value
      .data
      .try_into()
      .map_err(|_| "Invalid RandR property")?,
  );
  Ok(Some(if value.type_ == u32::from(AtomEnum::ATOM) {
    String::from_utf8(conn.get_atom_name(word)?.reply()?.name)?
  } else if value.type_ == u32::from(AtomEnum::INTEGER) {
    (word as i32).to_string()
  } else if value.type_ == u32::from(AtomEnum::CARDINAL) {
    word.to_string()
  } else {
    return Ok(None);
  }))
}

fn snapshot(read: Read) -> Result<Vec<Output>> {
  let (conn, screen) = x11rb::connect(None)?;
  let root = conn.setup().roots[screen].root;
  let version = conn.randr_query_version(1, 3)?.reply()?;
  if (version.major_version, version.minor_version) < (1, 3) {
    return Err("RandR 1.3 unavailable".into());
  }
  let inventory = matches!(read, Read::Inventory);
  // Probe connectors as xrandr -q does before capturing a rollback layout.
  if inventory {
    conn.randr_get_screen_resources(root)?.reply()?;
  }
  let resources = conn.randr_get_screen_resources_current(root)?.reply()?;
  let primary = conn.randr_get_output_primary(root)?.reply()?.output;
  let mut names = resources.names.as_slice();
  let mut modes = std::collections::HashMap::new();
  for mode in &resources.modes {
    let (name, rest) = names
      .split_at_checked(mode.name_len.into())
      .ok_or("Invalid mode name")?;
    modes.insert(mode.id, (mode, std::str::from_utf8(name)?));
    names = rest;
  }
  let mut outputs = Vec::new();
  for id in resources.outputs {
    let info = conn
      .randr_get_output_info(id, resources.config_timestamp)?
      .reply()?;
    if info.status != SetConfig::SUCCESS {
      return Err("RandR configuration changed".into());
    }
    if info.connection != randr::Connection::CONNECTED {
      if inventory && (info.crtc != 0 || info.connection != randr::Connection::DISCONNECTED) {
        return Err("Ambiguous RandR connection".into());
      }
      continue;
    }
    let mut output = Output {
      name: String::from_utf8(info.name)?,
      primary: primary == id,
      ..Default::default()
    };
    if matches!(&read, Read::Details(name) if *name != output.name) {
      continue;
    }
    if inventory {
      let atom = conn.intern_atom(true, b"EDID")?.reply()?.atom;
      if atom == 0 {
        return Err("Missing EDID".into());
      }
      let value = conn
        .randr_get_output_property(id, atom, AtomEnum::INTEGER, 0, 8192, false, false)?
        .reply()?;
      if value.format != 8 || value.bytes_after != 0 || value.data.is_empty() {
        return Err("Incomplete EDID".into());
      }
      output.edid = value.data;
    }
    if inventory || matches!(read, Read::Modes) {
      for mode_id in info.modes {
        let &(mode, name) = modes.get(&mode_id).ok_or("Missing output mode")?;
        output.modes.push((name.into(), rate(mode)));
      }
    }
    if !matches!(read, Read::Modes) && info.crtc != 0 {
      let crtc = conn
        .randr_get_crtc_info(info.crtc, resources.config_timestamp)?
        .reply()?;
      if crtc.status != SetConfig::SUCCESS || !crtc.outputs.contains(&id) {
        return Err("RandR configuration changed".into());
      }
      output.geometry = Some((crtc.width.into(), crtc.height.into(), crtc.x, crtc.y));
      let &(mode, name) = modes.get(&crtc.mode).ok_or("Missing current mode")?;
      if inventory {
        let t = conn
          .randr_get_crtc_transform(info.crtc)?
          .reply()?
          .current_transform;
        let pan = conn.randr_get_panning(info.crtc)?.reply()?;
        if crtc.rotation != randr::Rotation::ROTATE0
          || crtc.x < 0
          || crtc.y < 0
          || pan.status != SetConfig::SUCCESS
          || pan.width != 0
          || pan.height != 0
          || [
            t.matrix11, t.matrix12, t.matrix13, t.matrix21, t.matrix22, t.matrix23, t.matrix31,
            t.matrix32, t.matrix33,
          ] != [65536, 0, 0, 0, 65536, 0, 0, 0, 65536]
          || name != format!("{}x{}", crtc.width, crtc.height)
        {
          return Err("Complex RandR layout".into());
        }
        output.current = Some((name.into(), rate(mode)));
      }
      output.clock = Some((f64::from(mode.dot_clock) / 1000.).round_ties_even() / 1000.);
    }
    if matches!(read, Read::Details(_)) {
      for (name, key) in [
        ("subconnector", "subconnector"),
        ("link-status", "linkStatus"),
        ("max bpc", "maxBpc"),
      ] {
        if let Some(value) = property(&conn, id, name.as_bytes())? {
          output.properties.push((key, value));
        }
      }
    }
    outputs.push(output);
  }
  if inventory {
    let after = conn.randr_get_screen_resources_current(root)?.reply()?;
    if after.timestamp != resources.timestamp
      || after.config_timestamp != resources.config_timestamp
      || conn.randr_get_output_primary(root)?.reply()?.output != primary
    {
      return Err("RandR configuration changed".into());
    }
  }
  Ok(outputs)
}

#[test]
fn refresh_matches_xrandr() {
  let mut mode = ModeInfo {
    dot_clock: 148_350_000,
    htotal: 2200,
    vtotal: 1125,
    ..Default::default()
  };
  assert_eq!(rate(&mode), 59.94);
  mode.mode_flags = ModeFlag::DOUBLE_SCAN;
  assert_eq!(rate(&mode), 29.97);
  mode.mode_flags = ModeFlag::INTERLACE;
  mode.vtotal = 2250;
  assert_eq!(rate(&mode), 59.94);
  mode.htotal = 0;
  assert_eq!(rate(&mode), 0.);
}
