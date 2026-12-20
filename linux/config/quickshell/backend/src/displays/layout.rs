//! Only the portable subset of a detected display may enter a profile or trial.
use super::{wayland, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const ROTATIONS: [&str; 4] = ["normal", "left", "inverted", "right"];
pub const EDID_UNAVAILABLE: &str = "--CONNECTED-BUT-EDID-UNAVAILABLE--";

#[derive(Clone, Deserialize, Serialize)]
pub struct Output {
  pub connector: String,
  pub identity: String,
  pub enabled: bool,
  pub mode: String,
  #[serde(serialize_with = "number")]
  pub rate: f64,
  #[serde(serialize_with = "number")]
  pub scale: f64,
  pub rotation: String,
  pub x: i64,
  pub y: i64,
  pub primary: bool,
  #[serde(
    default,
    rename = "bitDepth",
    deserialize_with = "depth",
    skip_serializing_if = "Option::is_none"
  )]
  pub depth: Option<u8>,
}
fn number<S: serde::Serializer>(x: &f64, s: S) -> std::result::Result<S::Ok, S::Error> {
  if x.fract() == 0. {
    s.serialize_i64(*x as i64)
  } else {
    s.serialize_f64(*x)
  }
}
// Omitted depth is a legacy profile; an explicit null is not a valid edit.
fn depth<'de, D: serde::Deserializer<'de>>(d: D) -> std::result::Result<Option<u8>, D::Error> {
  u8::deserialize(d).map(Some)
}
#[derive(Serialize, PartialEq)]
pub struct Mode {
  pub mode: String,
  pub rate: f64,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Display {
  #[serde(flatten)]
  pub output: Output,
  pub description: String,
  pub modes: Vec<Mode>,
  #[serde(skip_serializing_if = "Option::is_none")]
  pub ten_bit_available: Option<bool>,
  #[serde(skip_serializing_if = "Option::is_none")]
  pub color_depth_reason: Option<&'static str>,
}
#[derive(Deserialize, Serialize)]
pub struct Profile {
  pub name: String,
  pub session: String,
  pub preferred: bool,
  pub outputs: Vec<Output>,
}
#[derive(Deserialize, Serialize)]
pub struct Store {
  pub version: u32,
  pub automatic: bool,
  pub profiles: Vec<Profile>,
}

pub fn session() -> &'static str {
  if wayland() {
    "wayland"
  } else {
    "x11"
  }
}
pub fn connector(name: &str) -> bool {
  (1..=100).contains(&name.len())
    && name
      .bytes()
      .all(|c| c.is_ascii_alphanumeric() || b"_.:-".contains(&c))
}
pub fn resolution(s: &str) -> bool {
  let valid = |v: &str| {
    (2..=5).contains(&v.len()) && !v.starts_with('0') && v.bytes().all(|c| c.is_ascii_digit())
  };
  s.split_once('x').is_some_and(|(w, h)| valid(w) && valid(h))
}
impl Output {
  pub fn edid_unavailable(&self) -> bool {
    self
      .identity
      .strip_prefix("edid:")
      .and_then(|id| id.strip_prefix(EDID_UNAVAILABLE))
      == Some(self.connector.as_str())
  }

  pub fn base(name: &str) -> Self {
    Self {
      connector: name.into(),
      identity: String::new(),
      enabled: false,
      mode: "1920x1080".into(),
      rate: 60.,
      scale: 1.,
      rotation: "normal".into(),
      x: 0,
      y: 0,
      primary: false,
      depth: None,
    }
  }
  pub fn transform(&self) -> Result<usize> {
    ROTATIONS
      .iter()
      .position(|s| *s == self.rotation)
      .ok_or_else(|| "Invalid display orientation".into())
  }
  pub fn first_mode(&mut self, modes: &[Mode]) {
    if let Some(mode) = modes.first() {
      self.mode.clone_from(&mode.mode);
      self.rate = mode.rate;
    }
  }
  pub fn reset(&mut self, display: &Display) {
    self.enabled = true;
    self.x = 0;
    self.y = 0;
    self.scale = 1.;
    self.rotation = "normal".into();
    self.first_mode(&display.modes);
  }
}
pub fn validate(outputs: &[Output]) -> Result<()> {
  if !(1..=32).contains(&outputs.len()) {
    return Err("A layout needs between 1 and 32 displays".into());
  }
  let mut names = HashSet::new();
  for o in outputs {
    if !connector(&o.connector) || !names.insert(&o.connector) {
      return Err("Display connectors must be unique names".into());
    }
    if o.identity.chars().count() > 4096 || o.identity.bytes().any(|c| c < 32) {
      return Err("Invalid display identity".into());
    }
    if !resolution(&o.mode) {
      return Err("Invalid display resolution".into());
    }
    if !(1.0..=1000.).contains(&o.rate)
      || !(0.5..=4.).contains(&o.scale)
      || !(0..=65535).contains(&o.x)
      || !(0..=65535).contains(&o.y)
    {
      return Err("Invalid display refresh rate, scale or position".into());
    }
    o.transform()?;
    if !matches!(o.depth, None | Some(8 | 10)) {
      return Err("Display color depth must be 8 or 10 bits".into());
    }
  }
  if !outputs.iter().any(|o| o.enabled) {
    return Err("At least one display must remain enabled".into());
  }
  if outputs.iter().filter(|o| o.enabled && o.primary).count() > 1 {
    return Err("Only one display can be primary".into());
  }
  Ok(())
}
impl Store {
  pub fn validate(&self) -> Result<()> {
    if self.version != 1 {
      return Err("Expected monitor profile store version 1".into());
    }
    let mut names = HashSet::new();
    for p in &self.profiles {
      if p.name.len() > 64
        || !p
          .name
          .as_bytes()
          .first()
          .is_some_and(u8::is_ascii_alphanumeric)
        || !p
          .name
          .bytes()
          .all(|c| c.is_ascii_alphanumeric() || b" _.-".contains(&c))
        || !names.insert(&p.name)
      {
        return Err("Profile names must be unique, 1–64 letters, numbers, spaces, dots, underscores or hyphens".into());
      }
      if !matches!(p.session.as_str(), "wayland" | "x11") {
        return Err("Invalid profile session".into());
      }
      validate(&p.outputs)?;
    }
    Ok(())
  }
  pub fn preferred(&self) -> Vec<&Profile> {
    let mut seen = HashSet::new();
    let mut profiles = self
      .profiles
      .iter()
      .filter(|p| p.session == session())
      .collect::<Vec<_>>();
    profiles.sort_by_key(|p| !p.preferred);
    profiles.retain(|p| seen.insert(topology(&p.outputs)));
    profiles
  }
}
pub fn clean(displays: &[Display]) -> Vec<Output> {
  displays.iter().map(|d| d.output.clone()).collect()
}
pub fn topology(outputs: &[Output]) -> Vec<String> {
  let mut keys = outputs
    .iter()
    .map(|o| {
      if o.identity.is_empty() {
        o.connector.clone()
      } else {
        o.identity.clone()
      }
    })
    .collect::<Vec<_>>();
  keys.sort_unstable();
  keys
}
pub fn resolve(saved: &[Output], connected: &[Display], exact: bool) -> Result<Vec<Output>> {
  let mut result = Vec::new();
  let mut used = HashSet::new();
  for old in saved {
    let mut candidates = connected
      .iter()
      .filter(|d| {
        let o = &d.output;
        !used.contains(&o.connector)
          && if old.identity.is_empty() {
            o.connector == old.connector
          } else {
            o.identity == old.identity
          }
      })
      .collect::<Vec<_>>();
    if candidates.len() > 1 {
      candidates.retain(|d| d.output.connector == old.connector);
    }
    let [display] = candidates.as_slice() else {
      if exact {
        return Err(format!("Display unavailable or ambiguous: {}", old.connector).into());
      }
      continue;
    };
    let actual = &display.output;
    // A connector placeholder cannot distinguish replacement displays.
    // Keep best-effort rollback available if a dock disappears mid-trial.
    if exact && actual.edid_unavailable() {
      return Err(format!("Display identity unavailable: {}", actual.connector).into());
    }
    let mut o = old.clone();
    o.connector.clone_from(&actual.connector);
    o.identity.clone_from(&actual.identity);
    if wayland() {
      o.depth = o.depth.or(actual.depth);
    }
    if exact && o.depth.is_some() {
      if !wayland() {
        return Err("Per-display color depth is only supported on Hyprland".into());
      }
      if o.enabled
        && o.depth != actual.depth
        && (actual.depth.is_none()
          || o.depth == Some(10) && display.ten_bit_available != Some(true))
      {
        return Err(
          display
            .color_depth_reason
            .unwrap_or("Color depth capability is unknown")
            .into(),
        );
      }
    }
    if exact
      && o.enabled
      && !display
        .modes
        .iter()
        .any(|m| m.mode == o.mode && (m.rate - o.rate).abs() < 0.15)
    {
      return Err(
        format!(
          "Unsupported mode for {}: {} @ {} Hz",
          o.connector, o.mode, o.rate
        )
        .into(),
      );
    }
    used.insert(&actual.connector);
    result.push(o);
  }
  if exact && used.len() != connected.len() {
    return Err("Connected displays changed. Refresh the layout before applying.".into());
  }
  if !exact {
    result.extend(
      connected
        .iter()
        .filter(|d| !used.contains(&d.output.connector))
        .map(|d| d.output.clone()),
    );
    if !result.is_empty() && !result.iter().any(|o| o.enabled) {
      let actual = connected
        .iter()
        .find(|d| d.output.connector == result[0].connector)
        .unwrap();
      result[0].reset(actual);
    }
  }
  validate(&result)?;
  Ok(result)
}
pub fn equal(expected: &[Output], actual: &[Display]) -> bool {
  expected.len() == actual.len()
    && expected.iter().all(|o| {
      actual.iter().any(|d| {
        let a = &d.output;
        a.connector == o.connector
          && a.enabled == o.enabled
          && (!o.enabled
            || (a.mode == o.mode
              && a.x == o.x
              && a.y == o.y
              && a.rotation == o.rotation
              && (a.rate - o.rate).abs() <= 0.15
              && (a.scale - o.scale).abs() <= 0.01
              && (o.depth.is_none() || o.depth == a.depth)
              && (wayland() || o.primary == a.primary)))
      })
    })
}
