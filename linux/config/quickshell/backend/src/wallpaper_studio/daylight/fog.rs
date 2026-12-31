use super::{smooth, solar, texture, Request, Terrain, View, Weather};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};

// Progress is anchored at the last observation. Interpolate on scheduled
// frames without writing again or letting a cooler reading bring fog back.
#[derive(Serialize, Deserialize)]
struct Mist {
  city: String,
  stamp: i64,
  initial_c: f64,
  cleared: f64,
  rate: f64,
}

impl Mist {
  fn progress(&self, time: i64) -> f64 {
    self.cleared + (time - self.stamp) as f64 * self.rate
  }
}

pub(super) fn remaining(r: &Request, dir: &Path) -> f64 {
  let (Some((stamp, city)), Some(temp)) = (&r.observation, r.temperature) else {
    return 0.;
  };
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
    return 0.;
  }
  let path = dir.join("mist.json");
  let old: Option<Mist> = fs::read(&path)
    .ok()
    .and_then(|b| serde_json::from_slice(&b).ok());
  let previous = old.filter(|m| {
    m.city == *city
      && m.stamp > 0
      && m.stamp <= *stamp
      && *stamp - m.stamp <= 5400
      && (0. ..=1.).contains(&m.cleared)
      && (0. ..=1.).contains(&m.rate)
  });
  let foggy = r.weather == "cloud-fog";
  if let Some(m) = &previous {
    if m.stamp == *stamp {
      return if foggy || m.rate == 0. {
        0.
      } else {
        smooth(1. - m.progress(now))
      };
    }
  }
  let next = if foggy {
    Mist {
      city: city.clone(),
      stamp: *stamp,
      initial_c: temp,
      cleared: 0.,
      rate: 0.,
    }
  } else {
    let Some(m) = previous else { return 0. };
    let cleared = m.progress(*stamp);
    if cleared >= 1. || weather.snow || weather.rain > 0. {
      let _ = fs::remove_file(path);
      return 0.;
    }
    let sun = solar(r, r.time).map_or(0., |(alt, _)| alt.to_radians().sin().max(0.));
    let warming = smooth((temp - m.initial_c) / 6.);
    let rate = (1. + 1.6 * sun * (1. - weather.cover) + 1.4 * warming) / 5400.;
    Mist {
      stamp: *stamp,
      cleared,
      rate,
      ..m
    }
  };
  if let Ok(mut tmp) = tempfile::NamedTempFile::new_in(dir) {
    if serde_json::to_writer(&mut tmp, &next).is_ok() {
      let _ = tmp.persist(path);
    }
  }
  if foggy {
    0.
  } else {
    smooth(1. - next.progress(now))
  }
}

// Surface observations cannot measure a vertical temperature gradient.
// Approximate a trapped cloud layer on cool, humid, mostly clear mornings.
pub(super) fn inversion(r: &Request, terrain: Terrain, alt: f64, hour: f64, direct: f64) -> f64 {
  use Terrain::*;
  let (Some((stamp, city)), Some(temp), Some(humidity)) =
    (&r.observation, r.temperature, r.humidity)
  else {
    return 0.;
  };
  if !matches!(
    terrain,
    Alpine | Fuji | Milford | Highlands | Fjord | Dolomites | Patagonia
  ) || !r.scheduled
    || r.preview
    || city.is_empty()
    || *stamp <= 0
    || !(0..1200).contains(&r.time.div_euclid(1000).saturating_sub(*stamp))
    || !matches!(
      r.weather.as_str(),
      "moon" | "sun" | "cloud-moon" | "cloud-sun"
    )
    || !(80. ..=100.).contains(&humidity)
    || !(-90. ..13.).contains(&temp)
  {
    return 0.;
  }
  let dawn = smooth((alt + 8.) / 9.) * smooth((23. - alt) / 18.) * smooth(-hour.sin() * 3.);
  dawn * smooth((humidity - 80.) / 16.) * smooth((13. - temp) / 10.) * direct * (1. - r.mist)
}

pub(super) fn columns(
  ridges: &[[f64; 5]],
  view: &View,
  shore: f64,
  remaining: f64,
) -> Vec<(f64, f64)> {
  ridges
    .iter()
    .enumerate()
    .map(|(i, heights)| {
      let x = view.x(i as f64 / ridges.len() as f64) + 12.;
      let pocket = smooth((heights[2] - 0.31) / 0.34);
      let shelter = (0.65 * pocket + if shore < 1. { 0.35 } else { 0. }).min(1.);
      let wisps = texture(x * 8., 3.);
      let density = remaining * (shelter + (1. - shelter) * remaining);
      let weight = density * (0.13 + 0.22 * shelter) * (0.7 + 0.3 * wisps);
      (weight * wisps, weight * (1. - wisps))
    })
    .collect()
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn inversion_is_limited_to_fresh_humid_mountain_mornings() {
    let mut r: Request = serde_json::from_value(serde_json::json!({
      "time":10000000,"scheduled":true,"preview":false,"source":"",
      "weather":"sun","observation":[10000,"Test"],"temperatureC":2,"humidity":96
    }))
    .unwrap();
    let dawn = |r: &Request| inversion(r, Terrain::Alpine, 3., -1., 1.);
    assert_eq!(dawn(&r), 1.);
    assert_eq!(inversion(&r, Terrain::Lagoon, 3., -1., 1.), 0.);
    assert_eq!(inversion(&r, Terrain::Fuji, 3., 1., 1.), 0.);
    assert_eq!(inversion(&r, Terrain::Fuji, 25., -1., 1.), 0.);
    r.mist = 1.;
    assert_eq!(dawn(&r), 0.);
    r.mist = 0.;
    r.humidity = Some(75.);
    assert_eq!(dawn(&r), 0.);
    r.humidity = Some(96.);
    r.time += 1200000;
    assert_eq!(dawn(&r), 0.);
  }

  #[test]
  fn valleys_and_water_hold_mist_longer_than_exposed_ground() {
    let view = View::new(160, 90, super::super::Terrain::Alpine);
    let fraction = |height, shore| {
      let density = |remaining| columns(&[[height; 5]], &view, shore, remaining)[0].1;
      density(0.5) / density(1.)
    };
    assert!(fraction(0.7, 1.) > fraction(0.3, 1.));
    assert!(fraction(0.3, 0.72) > fraction(0.3, 1.));
  }

  #[test]
  fn clearing_is_local_monotone_and_sensitive_to_warming_and_sun() {
    let fade = |hour: i64, temp| {
      let dir = tempfile::tempdir().unwrap();
      let t = 1782000000_i64 + hour * 3600;
      let mut r: Request = serde_json::from_value(serde_json::json!({
        "time":t*1000,"source":"","latitude":45,"longitude":0,"scheduled":true,
        "preview":false,"weather":"cloud-fog","temperatureC":5,"observation":[t,"Oslo"]
      }))
      .unwrap();
      let read = |r: &Request| remaining(r, dir.path());
      assert_eq!(read(&r), 0.);
      r.weather = "sun".into();
      r.time += 1200000;
      r.temperature = Some(temp);
      r.observation = Some((t + 1200, "Oslo".into()));
      assert_eq!(read(&r), 1.);
      r.time += 900000;
      let value = read(&r);
      assert!(value > 0. && value < 1.);
      r.preview = true;
      assert_eq!(read(&r), 0.);
      r.preview = false;
      r.observation = Some((t + 2100, "Bergen".into()));
      assert_eq!(read(&r), 0.);
      r.observation = Some((t + 2100, "Oslo".into()));
      r.temperature = Some(1.);
      assert_eq!(read(&r), value);
      r.time += 6000000;
      r.observation = Some((t + 8100, "Oslo".into()));
      assert_eq!(read(&r), 0.);
      value
    };
    assert!(fade(12, 11.) < fade(12, 5.));
    assert!(fade(12, 5.) < fade(0, 5.));
  }
}
