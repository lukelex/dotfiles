use super::{
  mix, smooth, texture, Color,
  Terrain::{self, *},
};
use chrono::{Datelike, NaiveDate};
use std::io;

// Evaluate the calendar once per frame. The landscape determines the climate;
// the user's coordinates still determine the sun and moon.
pub(super) struct Season {
  pub snow_shift: f64,
  pub winter: f64,
  pub bloom: f64,
  foliage: Color,
  strength: f64,
  frost: f64,
  water_tint: f64,
}

impl Season {
  pub fn new(terrain: Terrain, date: &str) -> io::Result<Self> {
    let mut s = Self {
      snow_shift: 0.,
      winter: 0.,
      bloom: 1.,
      foliage: [0.; 3],
      strength: 0.,
      frost: 0.,
      water_tint: 0.,
    };
    if date.is_empty() {
      return Ok(s);
    }
    let date = date
      .parse::<NaiveDate>()
      .map_err(|_| super::invalid("Invalid season date."))?;
    let year = if date.leap_year() { 366. } else { 365. };
    let south = matches!(
      terrain,
      Milford | Lagoon | Dunes | Iguazu | Seychelles | Patagonia
    );
    let day = (date.ordinal0() as f64 / year + if south { 0.5 } else { 0. }) * 365.;
    // Smooth overlapping windows wrap at New Year. Peaks are approximate
    // regional seasons, not forecasts of snow depth or flowering dates.
    let peak = |center: f64, width: f64| {
      let distance = ((day - center + 182.5).rem_euclid(365.) - 182.5).abs();
      smooth(1. - distance / width)
    };
    let summer = peak(202., 105.);
    let spring = peak(114., 65.);
    let autumn = peak(293., 60.);
    s.winter = peak(20., 98.);
    s.bloom = peak(101., 29.);
    s.foliage = mix([32., 116., 77.], [125., 166., 81.], spring);
    s.foliage = mix(s.foliage, [203., 102., 37.], autumn);
    s.foliage = mix(s.foliage, [120., 147., 162.], s.winter);
    s.strength = 0.20 + 0.30 * spring + 0.17 * summer + 0.55 * autumn + 0.17 * s.winter;
    s.water_tint = 0.15 * summer;
    match terrain {
      Alpine | Dolomites | Algonquin => {
        s.snow_shift = 0.32 * s.winter - 0.12 * summer + 0.055 * spring;
        s.frost = smooth((s.winter - 0.51) / 0.49);
      }
      Patagonia => {
        s.snow_shift = 0.19 * s.winter - 0.08 * summer;
        s.strength *= 0.52;
      }
      Highlands => {
        s.snow_shift = 0.36 * s.winter;
        s.foliage = mix(s.foliage, [138., 82., 125.], peak(236., 40.));
      }
      Tuscany => {
        s.foliage = mix(s.foliage, [222., 165., 65.], summer);
        s.strength += 0.28 * summer;
      }
      Fuji => s.snow_shift = 0.16 * s.winter - 0.19 * summer,
      Lofoten | Glacier | Fjord => {
        s.snow_shift = 0.18 * s.winter - 0.24 * summer;
        if terrain == Glacier {
          s.snow_shift *= 0.45;
        }
        s.strength *= 0.55;
      }
      Bamboo => {
        s.foliage = mix([48., 96., 61.], [145., 168., 71.], spring);
        s.strength = 0.42;
      }
      Canyon => {
        s.snow_shift = 0.32 * s.winter;
        s.strength *= 0.12;
      }
      Iceland => {
        s.snow_shift = 0.44 * s.winter;
        s.strength *= 0.20;
      }
      Milford => {
        // Evergreen rainforest and a marine fjord, even in July.
        s.snow_shift = 0.29 * s.winter + 0.12 * spring;
        s.foliage = mix([35., 82., 74.], [53., 126., 74.], summer);
        s.strength = 0.36;
      }
      Pillars => {
        s.snow_shift = 0.41 * s.winter;
        s.strength *= 0.76;
      }
      Lagoon | Seychelles | Iguazu | Dunes => {
        // Austral summer is the wetter part of the year.
        let wet = peak(208., 138.);
        s.winter = 0.;
        s.foliage = if terrain == Dunes {
          mix([170., 99., 47.], [120., 102., 69.], wet)
        } else {
          mix([79., 114., 71.], [13., 114., 83.], wet)
        };
        s.strength = 0.17 + 0.28 * wet;
        s.water_tint = 0.22 * (1. - wet);
      }
    }
    Ok(s)
  }

  pub fn base(&self, base: Color) -> Color {
    mix(base, self.foliage, self.strength * 0.35)
  }

  pub fn foliage(&self, c: Color, depth: f64, patch: f64, gain: Color) -> Color {
    if self.strength == 0. || depth == 0. {
      return c;
    }
    let tint = std::array::from_fn(|i| self.foliage[i] * gain[i] * (0.55 + 0.55 * patch));
    mix(c, tint, self.strength * depth * (0.4 + 0.6 * patch))
  }

  pub fn water(&self, c: Color, x: f64, y: f64, gain: Color) -> Color {
    let tint = std::array::from_fn(|i| [27., 157., 167.][i] * gain[i]);
    let water = mix(c, tint, self.water_tint);
    if self.frost == 0. {
      return water;
    }
    let sheet = texture(x * 12., y * 75.);
    let edge = (2. * x - 1.).abs() + 0.65 * sheet + 0.35 * (y - 0.8);
    let frozen = smooth((edge + self.frost - 1.67) / 0.22);
    let ice = std::array::from_fn(|i| [164., 201., 221.][i] * gain[i] * (0.8 + 0.2 * sheet));
    mix(water, ice, 0.88 * frozen)
  }

  pub fn bare(&self, x: f64, y: f64) -> bool {
    self.winter > 0. && self.winter > texture(x * 105., y * 60.)
  }

  pub fn branches(&self, c: Color, x: f64, y: f64, gain: Color) -> Color {
    let u = x.min(1. - x);
    if u > 0.2 || y < 0.43 || y > 0.72 {
      return c;
    }
    let bark = std::array::from_fn(|i| [54., 45., 55.][i] * gain[i]);
    let bend = 0.005 * (texture(y * 42., 0.) - 0.5);
    let mut opacity: f64 = 0.;
    for (root, top, lean) in [
      (0.035, 0.44, 0.08),
      (0.112, 0.54, -0.11),
      (0.165, 0.625, 0.06),
    ] {
      let top = if x > 0.5 { top + 0.065 } else { top };
      if y < top {
        continue;
      }
      let dx = u - root - bend - lean * (0.72 - y);
      let width = 0.001 + 0.023 * (y - top);
      opacity = opacity.max(smooth(1. - dx.abs() / width));
      for (fork, angle) in [
        (0.76, 0.49),
        (0.64, -0.57),
        (0.52, 0.64),
        (0.37, -0.38),
        (0.24, 0.35),
      ] {
        let rise = top + fork * (0.72 - top) - y;
        if rise < 0. {
          continue;
        }
        let length = (0.72 - top) * 0.47;
        let taper = smooth(1. - rise / length);
        let branch = (dx - angle * rise).abs();
        opacity = opacity.max(smooth(1. - branch / (0.001 + 0.003 * taper)) * taper);
      }
    }
    mix(c, bark, opacity * self.winter)
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn local_climates_and_disabled_defaults() {
    let season = |scene, date| Season::new(scene, date).unwrap();
    let jan = "2028-01-19";
    let jul = "2028-07-20";
    assert!(season(Alpine, jan).frost > 0.9);
    assert_eq!(season(Alpine, jul).frost, 0.);
    assert!(season(Milford, jul).snow_shift > season(Milford, jan).snow_shift);
    assert!(season(Patagonia, jul).snow_shift > season(Patagonia, jan).snow_shift);
    assert!(season(Algonquin, jan).frost > season(Algonquin, jul).frost);
    for scene in [Lagoon, Seychelles, Iguazu, Dunes] {
      assert_eq!(season(scene, jul).snow_shift, 0.);
      assert_eq!(season(scene, jul).winter, 0.);
    }
    assert!(season(Fuji, "2028-04-11").bloom > 0.98);
    assert_eq!(season(Fuji, jul).bloom, 0.);
    assert_eq!(season(Fuji, "").bloom, 1.);
    assert_eq!(season(Alpine, "").base(Alpine.base()), Alpine.base());
    assert!(Season::new(Alpine, "2027-02-29").is_err());
  }

  #[test]
  fn transitions_wrap_smoothly_including_leap_years() {
    for year in [2027, 2028] {
      let start = NaiveDate::from_ymd_opt(year, 1, 1).unwrap();
      let mut prev = Season::new(Alpine, &start.to_string()).unwrap();
      for day in 1..=366 {
        let date = start + chrono::Duration::days(day);
        let next = Season::new(Alpine, &date.to_string()).unwrap();
        assert!((next.snow_shift - prev.snow_shift).abs() < 0.01);
        assert!((next.frost - prev.frost).abs() < 0.05);
        prev = next;
      }
    }
  }
}
