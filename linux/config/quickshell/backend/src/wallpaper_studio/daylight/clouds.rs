use super::{smooth, texture_line, Color, Request, Weather};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};

const TRANSITION: i64 = 30 * 60;

#[derive(Serialize, Deserialize)]
struct Cover {
  city: String,
  start: i64,
  observed: i64,
  from: f64,
  to: f64,
}

impl Cover {
  fn at(&self, now: i64) -> f64 {
    if now - self.start >= TRANSITION {
      return self.to;
    }
    let t = smooth((now - self.start) as f64 / TRANSITION as f64);
    self.from + t * (self.to - self.from)
  }
}

// Advance only on a fresh scheduled observation. Repeated frames sample the
// same curve; a reversal begins at the previous curve's current value.
pub(super) fn load(r: &Request, dir: &Path) -> Option<f64> {
  let (stamp, city) = r.observation.as_ref()?;
  let now = r.time.div_euclid(1000);
  let weather = Weather::from_icon(&r.weather);
  if !r.scheduled
    || r.preview
    || city.is_empty()
    || *stamp <= 0
    || *stamp > now
    || now - stamp >= 1200
    || (!weather.clear && weather.cover == 0.)
  {
    return None;
  }
  let path = dir.join("clouds.json");
  let previous: Option<Cover> = fs::read(&path)
    .ok()
    .and_then(|b| serde_json::from_slice(&b).ok());
  let state = previous.filter(|p| {
    p.city == *city
      && p.start > 0
      && p.start <= p.observed
      && p.observed <= *stamp
      && *stamp - p.observed <= 3600
      && (0. ..=1.).contains(&p.from)
      && (0. ..=1.).contains(&p.to)
  });
  if let Some(old) = &state {
    if old.observed == *stamp {
      return Some(old.at(now));
    }
  }
  let mut next = state.unwrap_or_else(|| Cover {
    city: city.clone(),
    start: *stamp,
    observed: *stamp,
    from: weather.cover,
    to: weather.cover,
  });
  if next.to != weather.cover {
    next.from = next.at(*stamp);
    next.start = *stamp;
    next.to = weather.cover;
  }
  next.observed = *stamp;
  if let Ok(mut tmp) = tempfile::NamedTempFile::new_in(dir) {
    if serde_json::to_writer(&mut tmp, &next).is_ok() {
      let _ = tmp.persist(path);
    }
  }
  Some(next.at(now))
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn sky_interpolation_restarts_after_occlusion() {
    for daylight in [0., 0.5, 1.] {
      let mut row = sky(3840, 1., daylight, |i| [i as f64; 3]);
      for i in (0..230).chain(950..1120).chain(3800..3840) {
        assert!((row(i)[0] - i as f64).abs() < 1e-9);
      }
    }
  }

  #[test]
  fn interrupted_clearing_resumes_from_the_current_cover() {
    let dir = tempfile::tempdir().unwrap();
    let mut r: Request = serde_json::from_value(serde_json::json!({
      "source":"","scheduled":true,"preview":false,"time":10000000,
      "weather":"cloud","observation":[10000,"Test"]
    }))
    .unwrap();
    let sample = |r: &Request| load(r, dir.path());
    assert_eq!(sample(&r), Some(0.88));
    r.weather = "sun".into();
    r.time += 1200000;
    r.observation = Some((11200, "Test".into()));
    assert_eq!(sample(&r), Some(0.88));
    r.time += 900000;
    assert_eq!(sample(&r), Some(0.44));
    r.weather = "cloud-rain".into();
    r.observation = Some((12100, "Test".into()));
    r.preview = true;
    assert_eq!(sample(&r), None);
    r.preview = false;
    assert_eq!(sample(&r), Some(0.44));
    r.time += 900000;
    assert!(sample(&r).unwrap() > 0.44);
    r.time += 900000;
    assert_eq!(sample(&r), None);
    r.observation = Some((13900, "Test".into()));
    assert_eq!(sample(&r), Some(Weather::from_icon("cloud-rain").cover));
    r.observation = Some((13900, "Elsewhere".into()));
    r.weather = "sun".into();
    assert_eq!(sample(&r), Some(0.));
  }
}

pub(super) fn grade(c: Color, cover: f64) -> Color {
  let gray = c[0] * 0.25 + c[1] * 0.65 + c[2] * 0.1;
  super::mix(c, [gray * 0.78, gray * 0.87, gray], cover * 0.53)
}

pub(super) fn sky(
  width: usize,
  span: f64,
  daylight: f64,
  mut sample: impl FnMut(usize) -> Color,
) -> impl FnMut(usize) -> Color {
  // The finest billows span 1/20 of the scene. Even at night sample each
  // at least eight times; stars and the lunar disc bypass this interpolation.
  let step = ((width as f64 / span / (160. + 128. * daylight)) as usize).max(1);
  let mut end = 0;
  let mut slope = [0.; 3];
  let mut right = [0.; 3];
  let inv = 1. / step as f64;
  move |i| {
    if i >= end {
      let left = if i == end && end != 0 {
        right
      } else {
        sample(i)
      };
      end = i + step;
      right = sample(end);
      slope = std::array::from_fn(|k| (left[k] - right[k]) * inv);
    }
    std::array::from_fn(|k| right[k] + slope[k] * (end - i) as f64)
  }
}

// Interpolate the cloud opacity and brightness across short spans of sky.
pub(super) fn sample(
  y: f64,
  span: f64,
  offset: f64,
  width: usize,
  cover: f64,
  air: Color,
) -> impl FnMut(usize, Color) -> (Color, f64) {
  let mut veil = texture_line(y * 11.);
  let mut billows = texture_line(y * 45.);
  let fade = smooth(cover / 0.38);
  move |i: usize, c: Color| {
    let u = i as f64 / width as f64 * span + offset;
    let cloud = 0.68 * veil(u * 5.) + 0.32 * billows(u * 20.);
    let opacity = smooth((cloud + cover - 0.73) / 0.54) * fade;
    (super::mix(c, air.map(|k| k * (0.69 + cloud * 0.47)), opacity), opacity)
  }
}
