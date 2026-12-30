use super::{smooth, solar, Request, Weather};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};

// Relative coverage for the illustration, not a measurement of snowfall.
#[derive(Clone, Copy, Default, Serialize, Deserialize, PartialEq, Debug)]
pub(super) struct Pack {
  pub open: f64,
  pub sheltered: f64,
  pub wet: f64,
}

impl Pack {
  pub fn cover(self, y: f64, shade: f64) -> f64 {
    let protection = smooth((0.69 - y) / 0.5);
    self.open + (self.sheltered - self.open) * (protection + (1. - protection) * shade)
  }

  fn advance(mut self, hours: f64, falling: bool, temp: f64, sun: f64) -> Self {
    // Bound extrapolation across suspend or a missed weather refresh.
    let melt = hours * (0.012 + 0.055 * temp.max(0.) + 0.16 * sun * smooth((temp + 4.) / 6.));
    let fresh = if falling { 0.62 * hours.min(0.5) } else { 0. };
    let lost = self.open.min(melt);
    self.open = (self.open - lost + fresh).min(1.);
    self.sheltered = ((self.sheltered - melt * 0.52).max(0.) + fresh).min(1.);
    self.wet = ((self.wet - hours * 0.36).max(0.) + 2. * lost).min(0.62);
    self
  }
}

pub(super) fn load(r: &Request, dir: &Path) -> Option<Pack> {
  let (stamp, city) = r.observation.as_ref()?;
  let temp = r.temperature?;
  let weather = Weather::from_icon(&r.weather);
  if r.preview
    || !r.scheduled
    || city.is_empty()
    || *stamp <= 0
    || !(0..=1200).contains(&(r.time.div_euclid(1000) - stamp))
    || (!weather.clear && weather.cover == 0.)
  {
    return None;
  }
  let path = dir.join("snow.json");
  let previous: Option<(i64, String, Pack)> = fs::read(&path)
    .ok()
    .and_then(|bytes| serde_json::from_slice(&bytes).ok());
  let pack = match previous {
    Some((last, place, pack))
      if &place == city
        && last > 0
        && last <= *stamp
        && *stamp - last <= 21600
        && (0. ..=1.).contains(&pack.sheltered)
        && (0. ..=pack.sheltered).contains(&pack.open)
        && (0. ..=1.).contains(&pack.wet) =>
    {
      if last == *stamp {
        return Some(pack);
      }
      let alt = solar(r, r.time).ok()?.0;
      let sun = alt.to_radians().sin().max(0.) * (1. - weather.cover);
      pack.advance((*stamp - last) as f64 / 3600., weather.snow, temp, sun)
    }
    _ if weather.snow => Pack {
      open: 0.15,
      sheltered: 0.15,
      wet: 0.,
    },
    _ => return None,
  };
  if pack == Pack::default() {
    let _ = fs::remove_file(path);
    return None;
  }
  // One disposable record for all scenes and displays. No synchronous flush.
  if let Ok(mut tmp) = tempfile::NamedTempFile::new_in(dir) {
    if serde_json::to_writer(&mut tmp, &(stamp, city, pack)).is_ok() {
      let _ = tmp.persist(path);
    }
  }
  Some(pack)
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn thaw_leaves_damp_ground_and_protected_snow() {
    let full = Pack::default()
      .advance(0.5, true, -3., 0.)
      .advance(0.5, true, -3., 0.);
    let warm = full.advance(0.5, false, 6., 1.);
    assert!(warm.open < full.advance(0.5, false, 6., 0.).open);
    assert!(warm.open < full.advance(0.5, false, -3., 1.).open);
    assert!(warm.cover(0.2, 0.) > warm.cover(0.6, 0.));
    assert!(warm.cover(0.6, 1.) > warm.cover(0.6, 0.));
    assert!(warm.wet > 0.);
    assert_eq!(
      warm.advance(4., false, 10., 1.).advance(2., false, 10., 1.),
      Pack::default()
    );
  }

  #[test]
  fn only_new_local_observations_accumulate() {
    let dir = tempfile::tempdir().unwrap();
    let mut r: Request = serde_json::from_value(serde_json::json!({
      "time":10000000,"latitude":45,"longitude":0,"source":"","preview":false,
      "scheduled":true,"weather":"cloud-snow","observation":[10000,"Oslo"],"temperatureC":-3
    }))
    .unwrap();
    let read = |r: &Request| load(r, dir.path());
    let first = read(&r).unwrap();
    r.time += 600000;
    assert_eq!(read(&r), Some(first));
    r.observation = Some((10600, "Oslo".into()));
    r.preview = true;
    assert_eq!(read(&r), None);
    r.preview = false;
    assert!(read(&r).unwrap().open > first.open);
    r.weather = "sun".into();
    r.observation = Some((10600, "Bergen".into()));
    assert_eq!(read(&r), None);
    r.observation = Some((10600, "Oslo".into()));
    r.time += 1300000;
    assert_eq!(read(&r), None);
  }
}
