use super::{layout::*, wayland, Result};
use crate::randr::{self, Read};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{collections::HashMap, fs, path::Path, process::Command};

pub fn command(cmd: &mut Command) -> Result<String> {
  let out = qs_backend::query::run(cmd, 10, None)?;
  if !out.status.success() {
    let error = if out.stderr.is_empty() {
      out.stdout
    } else {
      out.stderr
    };
    return Err(
      format!(
        "{} failed: {}",
        cmd.get_program().to_string_lossy(),
        String::from_utf8_lossy(&error).trim()
      )
      .into(),
    );
  }
  Ok(String::from_utf8(out.stdout)?)
}

#[derive(Default)]
struct Edid {
  name: String,
  ten_bit: Option<bool>,
  max_tmds: Option<u16>,
}
fn edid(bytes: &[u8]) -> Edid {
  let mut info = Edid::default();
  if bytes.len() < 128 || !bytes.starts_with(&[0, 255, 255, 255, 255, 255, 255, 0]) {
    return info;
  }
  let valid = |block: &[u8]| block.iter().copied().fold(0u8, u8::wrapping_add) == 0;
  let depth = (bytes[20] >> 4) & 7;
  if valid(&bytes[..128])
    && bytes[18] == 1
    && bytes[19] >= 4
    && bytes[20] & 128 != 0
    && (1..=6).contains(&depth)
  {
    info.ten_bit = Some(depth >= 3);
  }
  for descriptor in bytes[54..126].chunks_exact(18) {
    if descriptor.starts_with(&[0, 0, 0, 252]) {
      info.name = String::from_utf8_lossy(&descriptor[5..]).trim().into();
    }
  }
  for block in bytes[128..].chunks_exact(128) {
    if block[0] != 2 || !(4..=127).contains(&block[2]) {
      continue;
    }
    let mut data = &block[4..block[2] as usize];
    while let Some((&tag, rest)) = data.split_first() {
      let len = (tag & 31) as usize;
      if rest.len() < len {
        break;
      }
      let payload = &rest[..len];
      data = &rest[len..];
      if tag >> 5 != 3 {
        continue;
      }
      let limit = if payload.starts_with(&[3, 12, 0]) {
        if len >= 6 && valid(block) {
          info.ten_bit = Some(payload[5] & 16 != 0);
        }
        payload.get(6)
      } else if payload.starts_with(&[216, 93, 196]) {
        payload.get(4)
      } else {
        None
      };
      if let Some(&rate) = limit.filter(|&&v| v != 0) {
        info.max_tmds = info.max_tmds.max(Some(u16::from(rate) * 5));
      }
    }
  }
  info
}
fn advertised(name: &str, aliases: bool) -> Option<Edid> {
  let suffix = format!("-{name}");
  let alias = suffix.replace("HDMI-", "HDMI-A-");
  let mut cards = fs::read_dir("/sys/class/drm").ok()?.flatten().filter(|e| {
    let file = e.file_name();
    let s = file.to_string_lossy();
    s.starts_with("card") && (s.ends_with(&suffix) || aliases && s.ends_with(&alias))
  });
  let card = cards.next()?;
  if cards.next().is_some() {
    return None;
  }
  Some(edid(&fs::read(card.path().join("edid")).ok()?))
}
pub fn details(name: &str) -> Result<Value> {
  if !connector(name) {
    return Err("Invalid connector".into());
  }
  let mut data = json!({"connector":name,"pixelClockMHz":null,"subconnector":null,"linkStatus":null,"maxBpc":null,
    "activeBpc":null,"negotiatedGbps":null,"dsc":null,"estimated8BitRgbGbps":null,"monitorName":"","maxTmdsMHz":null});
  if let Some(info) = advertised(name, true) {
    data["monitorName"] = json!(info.name);
    data["maxTmdsMHz"] = json!(info.max_tmds);
    data["tenBit"] = json!(info.ten_bit);
  }
  if !wayland() {
    if let Some(outputs) = randr::query(Read::Details(name.into())) {
      for output in outputs {
        for (field, value) in output.properties {
          data[field] = json!(value);
        }
        if let Some(clock) = output.clock {
          data["pixelClockMHz"] = json!(clock);
          data["estimated8BitRgbGbps"] = json!(clock * 24. / 1000.);
        }
      }
      return Ok(data);
    }
    let mut active = false;
    for line in command(Command::new("xrandr").arg("--verbose"))?.lines() {
      if !line.is_empty() && !line.starts_with(char::is_whitespace) {
        active = line
          .strip_prefix(name)
          .is_some_and(|s| s.starts_with(" connected"));
      } else if active {
        for (key, field) in [
          ("subconnector:", "subconnector"),
          ("link-status:", "linkStatus"),
          ("max bpc:", "maxBpc"),
        ] {
          if let Some(value) = line.trim().strip_prefix(key) {
            data[field] = json!(value.trim());
          }
        }
        if line.contains("*current") {
          if let Some(clock) = line
            .split_whitespace()
            .find_map(|s| s.strip_suffix("MHz")?.parse::<f64>().ok())
          {
            data["pixelClockMHz"] = json!(clock);
            data["estimated8BitRgbGbps"] = json!(clock * 24. / 1000.);
          }
        }
      }
    }
  }
  Ok(data)
}

pub fn parse(config: &str, fingerprint: &str) -> Result<Vec<Output>> {
  let identities = fingerprint
    .lines()
    .filter_map(|line| line.split_once(char::is_whitespace))
    .collect::<HashMap<_, _>>();
  let mut outputs = Vec::new();
  for line in config.lines() {
    let (k, v) = line
      .trim()
      .split_once(char::is_whitespace)
      .unwrap_or((line.trim(), ""));
    let v = v.trim();
    if k == "output" {
      let mut output = Output::base(v);
      if let Some(id) = identities.get(v) {
        let id = id.trim();
        // autorandr expects its connector-specific placeholder verbatim in
        // setup files. Only actual EDID hex strings are case insensitive.
        output.identity = if id.strip_prefix(EDID_UNAVAILABLE) == Some(v) {
          format!("edid:{id}")
        } else {
          format!("edid:{}", id.to_lowercase())
        };
      }
      outputs.push(output);
      continue;
    }
    let Some(o) = outputs.last_mut() else {
      continue;
    };
    match k {
      "mode" => {
        o.mode = v.into();
        o.enabled = true;
      }
      "pos" => {
        let (x, y) = v.split_once('x').ok_or("Invalid display position")?;
        o.x = x.parse()?;
        o.y = y.parse()?;
      }
      "rate" => o.rate = v.parse()?,
      "rotate" => o.rotation = v.into(),
      "primary" => o.primary = true,
      "transform" => {
        let matrix = v
          .split(',')
          .map(|s| s.trim().parse::<f64>())
          .collect::<std::result::Result<Vec<_>, _>>()?;
        if matrix.len() != 9
          || matrix[0] <= 0.
          || matrix != [matrix[0], 0., 0., 0., matrix[0], 0., 0., 0., 1.]
        {
          return Err("Non-uniform X11 transforms must be edited with xrandr".into());
        }
        o.scale = (10000. / matrix[0]).round_ties_even() / 10000.;
      }
      "reflect" if v != "normal" => {
        return Err("Reflected X11 layouts must be edited with xrandr".into())
      }
      _ => {}
    }
  }
  outputs.retain(|o| !o.identity.is_empty());
  Ok(outputs)
}
pub fn import(dir: &Path) -> Result<Vec<Profile>> {
  let mut paths = fs::read_dir(dir)?
    .map(|e| e.map(|d| d.path()))
    .collect::<std::io::Result<Vec<_>>>()?;
  paths.sort();
  let mut profiles = Vec::new();
  for path in paths {
    if path.join("config").is_file() && path.join("setup").is_file() {
      profiles.push(Profile {
        name: path.file_name().unwrap().to_string_lossy().into_owned(),
        session: "x11".into(),
        preferred: true,
        outputs: parse(
          &fs::read_to_string(path.join("config"))?,
          &fs::read_to_string(path.join("setup"))?,
        )?,
      });
    }
  }
  let store = Store {
    profiles,
    version: 1,
    automatic: true,
  };
  store.validate()?;
  Ok(store.profiles)
}
fn native_modes(outputs: Vec<randr::Output>) -> HashMap<String, Vec<Mode>> {
  let mut all = HashMap::new();
  for output in outputs {
    let mut modes = Vec::new();
    for (mode, rate) in output.modes {
      if resolution(&mode) {
        let item = Mode { mode, rate };
        if !modes.contains(&item) {
          modes.push(item);
        }
      }
    }
    all.insert(output.name, modes);
  }
  all
}

fn x11_modes() -> Result<HashMap<String, Vec<Mode>>> {
  if let Some(outputs) = randr::query(Read::Modes) {
    return Ok(native_modes(outputs));
  }
  let mut all = HashMap::<String, Vec<Mode>>::new();
  let mut current = None;
  let raw = command(Command::new("xrandr").arg("--query"))?;
  for line in raw.lines() {
    let mut words = line.split_whitespace();
    let Some(first) = words.next() else {
      continue;
    };
    if !line.starts_with(char::is_whitespace) {
      current = (words.next() == Some("connected")).then_some(first);
    } else if let Some(name) = current.filter(|_| resolution(first)) {
      let modes = all.entry(name.into()).or_default();
      for rate in words.filter_map(|s| s.trim_end_matches(['*', '+']).parse::<f64>().ok()) {
        let item = Mode {
          mode: first.into(),
          rate,
        };
        if !modes.contains(&item) {
          modes.push(item);
        }
      }
    }
  }
  Ok(all)
}
fn simple_layout(screens: &[randr::Output]) -> Option<Vec<Output>> {
  use std::fmt::Write;
  let mut outputs = Vec::new();
  for s in screens {
    // autorandr may suppress an internal panel when the lid is closed.
    if (screens.len() > 1 && (s.name.starts_with("eDP") || s.name.starts_with("LVDS")))
      || !connector(&s.name)
      || !s.edid.starts_with(&[0, 255, 255, 255, 255, 255, 255, 0])
      || s.edid.len() != (usize::from(*s.edid.get(126)?) + 1) * 128
      || s
        .edid
        .chunks_exact(128)
        .any(|block| block.iter().copied().fold(0u8, u8::wrapping_add) != 0)
    {
      return None;
    }
    let mut output = Output::base(&s.name);
    output.identity.push_str("edid:");
    for byte in &s.edid {
      write!(output.identity, "{byte:02x}").ok()?;
    }
    if let Some((_, _, x, y)) = s.geometry {
      let current = s.current.as_ref()?;
      if !resolution(&current.0) || current.1 <= 0. || !s.modes.contains(current) {
        return None;
      }
      output.enabled = true;
      output.primary = s.primary;
      output.mode.clone_from(&current.0);
      output.rate = current.1;
      output.x = x.into();
      output.y = y.into();
    }
    outputs.push(output);
  }
  if !outputs.iter().any(|o| o.enabled) {
    return None;
  }
  // Match autorandr's stable configuration order, including disabled outputs.
  outputs.sort_by_key(|o| if o.enabled { o.x + 10000 * o.y } else { -1 });
  Some(outputs)
}

fn x11() -> Result<Vec<Display>> {
  let native = randr::query(Read::Inventory)
    .and_then(|screens| Some((simple_layout(&screens)?, native_modes(screens))));
  let (outputs, mut all) = if let Some(pair) = native {
    pair
  } else {
    let outputs = parse(
      &command(Command::new("autorandr").arg("--config"))?,
      &command(Command::new("autorandr").arg("--fingerprint"))?,
    )?;
    (outputs, x11_modes()?)
  };
  outputs
    .into_iter()
    .map(|mut o| {
      let modes = all.remove(o.connector.as_str()).unwrap_or_default();
      let id = if o.edid_unavailable() {
        ""
      } else {
        &o.identity[5..]
      };
      if !id.is_ascii() || id.len() % 2 != 0 {
        return Err("Invalid display EDID".into());
      }
      let bytes = (0..id.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&id[i..i + 2], 16))
        .collect::<std::result::Result<Vec<_>, _>>()?;
      let mut description = edid(&bytes).name;
      if description.is_empty() {
        description.clone_from(&o.connector);
      }
      if !o.enabled {
        o.first_mode(&modes);
      }
      Ok(Display {
        output: o,
        modes,
        description,
        ten_bit_available: None,
        color_depth_reason: None,
      })
    })
    .collect()
}

#[test]
fn native_layout_matches_autorandr_and_defers_ambiguous_outputs() {
  let mut bytes = vec![0; 128];
  bytes[1..7].fill(255);
  bytes[127] = 6;
  let mode = ("1920x1080".to_owned(), 59.94);
  let mut screens = [
    randr::Output {
      name: "DP-1".into(),
      primary: true,
      geometry: Some((1920, 1080, 80, 10)),
      current: Some(mode.clone()),
      modes: vec![mode],
      edid: bytes.clone(),
      ..Default::default()
    },
    randr::Output {
      name: "DP-2".into(),
      edid: bytes,
      ..Default::default()
    },
  ];
  let hex = format!("00ffffffffffff{}06", "00".repeat(120));
  let expected = parse(
    "output DP-2\noff\noutput DP-1\nmode 1920x1080\npos 80x10\nprimary\nrate 59.94",
    &format!("DP-1 {hex}\nDP-2 {hex}"),
  )
  .unwrap();
  assert_eq!(json!(simple_layout(&screens).unwrap()), json!(expected));
  screens[1].name = "eDP-1".into();
  assert!(simple_layout(&screens).is_none());
  screens[0].edid[127] = 0;
  assert!(simple_layout(&screens[..1]).is_none());
  screens[0].edid.clear();
  assert!(simple_layout(&screens[..1]).is_none());
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Monitor {
  name: String,
  description: Option<String>,
  width: Option<u32>,
  height: Option<u32>,
  refresh_rate: Option<f64>,
  scale: Option<f64>,
  x: Option<i64>,
  y: Option<i64>,
  transform: Option<usize>,
  disabled: Option<bool>,
  current_format: Option<String>,
  available_modes: Option<Vec<String>>,
}
fn hyprland() -> Result<Vec<Display>> {
  let monitors: Vec<Monitor> = qs_backend::hypr::json("monitors all", 10)?;
  let mut displays = Vec::new();
  let (mut x, mut y) = (0, 0);
  for m in monitors {
    let mut o = Output::base(&m.name);
    if let Some(desc) = m.description.as_ref().filter(|s| !s.is_empty()) {
      o.identity = format!("description:{desc}");
    }
    o.rotation = ROTATIONS
      .get(m.transform.unwrap_or_default())
      .ok_or("Reflected Wayland displays must be edited with Hyprland")?
      .to_string();
    o.mode = format!("{}x{}", m.width.unwrap_or(1920), m.height.unwrap_or(1080));
    o.enabled = !m.disabled.unwrap_or(false);
    o.rate = m.refresh_rate.filter(|v| *v != 0.).unwrap_or(60.);
    o.scale = m.scale.unwrap_or(1.);
    o.x = m.x.unwrap_or(0);
    o.y = m.y.unwrap_or(0);
    x = x.min(o.x);
    y = y.min(o.y);
    let modes = m
      .available_modes
      .unwrap_or_default()
      .iter()
      .filter_map(|s| {
        let (mode, hz) = s.trim_end_matches("Hz").split_once('@')?;
        if !resolution(mode) {
          return None;
        }
        Some(Mode {
          mode: mode.into(),
          rate: hz.parse().ok()?,
        })
      })
      .collect::<Vec<_>>();
    if !o.enabled {
      o.first_mode(&modes);
    }
    o.depth = match m.current_format.as_deref() {
      Some("XRGB2101010" | "ARGB2101010" | "XBGR2101010" | "ABGR2101010") => Some(10),
      Some("XRGB8888" | "ARGB8888" | "XBGR8888" | "ABGR8888") => Some(8),
      _ => None,
    };
    let capability = advertised(&m.name, false).and_then(|e| e.ten_bit);
    let (available,reason)=match (o.depth,capability){
      (Some(10),_)=>(true,"10-bit output is active. Changes still require Apply and Keep."),
      (None,_)=>(false,"Current color depth is unknown."),
      (_,Some(true))=>(true,"Monitor advertises 10-bit color. Apply tests this mode and connection; Keep requires confirmed 10-bit output."),
      (_,Some(false))=>(false,"Monitor does not advertise 10-bit color."),
      _=>(false,"10-bit support could not be determined from this connection."),
    };
    displays.push(Display {
      output: o,
      description: m.description.unwrap_or(m.name),
      modes,
      ten_bit_available: Some(available),
      color_depth_reason: Some(reason),
    });
  }
  for d in &mut displays {
    d.output.x = d
      .output
      .x
      .checked_sub(x)
      .ok_or("Invalid display position")?;
    d.output.y = d
      .output
      .y
      .checked_sub(y)
      .ok_or("Invalid display position")?;
  }
  Ok(displays)
}
pub fn discover() -> Result<Vec<Display>> {
  if wayland() {
    hyprland()
  } else {
    x11()
  }
}

#[test]
fn advertised_depth_requires_checksum_and_is_not_link_speed() {
  let mut data = [0u8; 256];
  data[..8].copy_from_slice(&[0, 255, 255, 255, 255, 255, 255, 0]);
  data[18..21].copy_from_slice(&[1, 4, 176]);
  let checksum = |s: &[u8]| 0u8.wrapping_sub(s.iter().copied().fold(0u8, u8::wrapping_add));
  data[127] = checksum(&data[..127]);
  assert_eq!(edid(&data).ten_bit, Some(true));
  data[20] = 160;
  assert_eq!(edid(&data).ten_bit, None);
  data[128..146].copy_from_slice(&[
    2, 3, 18, 0, 103, 3, 12, 0, 0, 0, 16, 60, 101, 216, 93, 196, 1, 120,
  ]);
  data[255] = checksum(&data[128..255]);
  assert_eq!(edid(&data).ten_bit, Some(true));
  assert_eq!(edid(&data).max_tmds, Some(600));
  data[138] = 0;
  assert_eq!(edid(&data).ten_bit, None);
  data[255] = checksum(&data[128..255]);
  assert_eq!(edid(&data).ten_bit, Some(false));
}
