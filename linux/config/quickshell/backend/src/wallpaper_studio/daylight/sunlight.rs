use super::{mix, smooth, Color, View};

pub(super) fn silver_snow(palette: &mut [Color; 2], strength: f64) {
  palette[1] = mix(palette[1], [205., 226., 252.], 0.42 * strength);
}

#[derive(Clone, Copy, Default)]
struct Face {
  contrast: f64,
  glow: f64,
}

pub(super) struct Sunlight {
  faces: Vec<[Face; 6]>,
  crest: Vec<f64>,
}

impl Sunlight {
  pub(super) fn moonlit(
    ridges: &[[f64; 5]],
    art: Option<&[u8]>,
    view: &View,
    moon: &super::Moon,
    strength: f64,
  ) -> Self {
    let width = ridges.len();
    let step = view.span * (16. / 9.) / width as f64;
    let radius = (0.018 / step).round().max(1.) as usize;
    let side = (moon.x - 0.5) / 0.31;
    let elevation = moon.altitude.to_radians().sin();
    // Project each blocker down the ridge towards the unlit side.
    // Near culmination, the nearly vertical ray clears adjacent peaks.
    let fall = step * elevation / side.abs().max(0.001);
    let mut faces = vec![[Face::default(); 6]; width];
    let mut crest = vec![];
    if let Some(bytes) = art {
      crest.resize(width, 1.);
      // The cached layer appends one alpha plane after the RGBA pixels.
      let height = bytes.len() / (width * 5);
      // Sample the broad silhouette, not individual leaves.
      for row in (0..height).step_by(4) {
        let y = view.y(row as f64 / height as f64);
        for (i, top) in crest.iter_mut().enumerate() {
          if *top == 1. && bytes[(row * width + i) * 4 + 3] >= 96 {
            *top = y;
          }
        }
      }
    }
    for k in 0..if art.is_some() { 6 } else { 5 } {
      let top = |i: usize| if k == 5 { crest[i] } else { ridges[i][k] };
      let mut horizon = f64::INFINITY;
      for n in 0..width {
        let i = if side < 0. { n } else { width - 1 - n };
        let left = i.saturating_sub(radius);
        let right = (i + radius).min(width - 1);
        let slope = (top(right) - top(left)) / (2. * radius as f64 * step);
        let incidence = (elevation + side * slope) / (1. + slope * slope).sqrt();
        let shadow = smooth((top(i) - horizon) / 0.065);
        let contrast = 0.22 * incidence.clamp(-0.6, 1.) - 0.04;
        faces[i][k].contrast = strength * (contrast * (1. - shadow) - 0.23 * shadow);
        horizon = horizon.min(top(i)) + fall;
      }
    }
    Self { faces, crest }
  }

  pub(super) fn shade(&self, col: usize, k: usize) -> f64 {
    self
      .faces
      .get(col)
      .map_or(0., |faces| (-faces[k].contrast / 0.18).clamp(0., 1.))
  }

  // The five ridge profiles and optional illustrated silhouette use scene
  // coordinates, with smaller y values representing higher summits.
  pub(super) fn new(
    ridges: &[[f64; 5]],
    art: Option<&[u8]>,
    height: usize,
    view: &View,
    altitude: f64,
    hour: f64,
    direct: f64,
  ) -> Self {
    let side = hour.sin();
    let strength = direct * side.abs();
    if altitude <= -5. || strength == 0. {
      return Self {
        faces: vec![],
        crest: vec![],
      };
    }
    let width = ridges.len();
    let mut faces = vec![[Face::default(); 6]; width];
    let mut crest = vec![];
    if let Some(bytes) = art {
      crest.resize(width, 1.);
      for (row, line) in bytes.chunks_exact(width * 4).take(height).enumerate() {
        let y = view.y(row as f64 / height as f64);
        for (top, pixel) in crest.iter_mut().zip(line.chunks_exact(4)) {
          if *top == 1. && pixel[3] >= 96 {
            *top = y;
          }
        }
      }
    }
    let step = view.span * (16. / 9.) / width as f64;
    let radius = (0.018 / step).round().max(1.) as usize;
    let fall = altitude.clamp(0., 88.).to_radians().tan() * step / side.abs();
    let daylight = strength * smooth(altitude / 5.);
    let twilight = strength * smooth((altitude + 5.) / 4.) * smooth((10. - altitude) / 10.);
    // Sweep from the sun-facing edge. Carry the highest projected blocker
    // forward one column at a time instead of tracing rays per pixel.
    for k in 0..if art.is_some() { 6 } else { 5 } {
      let top = |i: usize| if k == 5 { crest[i] } else { ridges[i][k] };
      let mut horizon = f64::INFINITY;
      for n in 0..width {
        let i = if side < 0. { n } else { width - 1 - n };
        let left = i.saturating_sub(radius);
        let right = (i + radius).min(width - 1);
        let slope = (top(right) - top(left)) / (2. * radius as f64 * step);
        let facing = (slope * side.signum()).clamp(-1., 1.);
        let shade = smooth((top(i) - horizon) / 0.065);
        faces[i][k] = Face {
          contrast: daylight * (0.12 * facing * (1. - shade) - 0.18 * shade),
          glow: twilight * (0.55 + 0.45 * facing) * (1. - 0.75 * shade),
        };
        horizon = horizon.min(top(i)) + fall;
      }
    }
    Self { faces, crest }
  }

  pub(super) fn foreground(&self, c: Color, col: usize, y: f64) -> Color {
    let Some(top) = self.crest.get(col) else {
      return c;
    };
    self.light(c, col, 5, y - top, 0.)
  }

  pub(super) fn light(&self, c: Color, col: usize, k: usize, depth: f64, snow: f64) -> Color {
    let Some(column) = self.faces.get(col) else {
      return c;
    };
    let face = column[k];
    // A silhouette describes the slope close to the crest. Let the
    // painted ground take over below it, especially under trees.
    let contrast = face.contrast * smooth(1. - depth / 0.18);
    let c = c.map(|v| v * (1. + contrast));
    if snow == 0. || face.glow == 0. {
      return c;
    }
    let glow = face.glow * snow * smooth(1. - depth / 0.15);
    mix(c, [255., 143., 106.], glow * 0.78)
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  use crate::wallpaper_studio::daylight::Terrain;

  #[test]
  fn silver_keeps_snow_in_shadow_blue() {
    let mut snow = [[42., 58., 85.], [88., 112., 166.]];
    let original = snow;
    silver_snow(&mut snow, 0.);
    assert_eq!(snow, original);
    silver_snow(&mut snow, 1.);
    assert_eq!(snow[0], original[0]);
    assert!(snow[1][0] > original[1][0] && snow[1][2] > snow[1][0]);
  }

  #[test]
  fn lunar_exposure_tracks_the_face_and_phase() {
    let ridges: Vec<_> = (0..160).map(|i| [0.2 + i as f64 * 0.01; 5]).collect();
    let view = View::new(160, 90, Terrain::Alpine);
    let sample = |x, strength| {
      let moon = super::super::Moon {
        x,
        altitude: 20.,
        ..super::super::moon(0, 0., 0.)
      };
      Sunlight::moonlit(&ridges, None, &view, &moon, strength).light([100.; 3], 40, 0, 0., 0.)[0]
    };
    assert!(sample(0.75, 1.) > sample(0.25, 1.));
    assert!(sample(0.75, 1.) > sample(0.75, 0.5));
    assert_eq!(sample(0.75, 0.), 100.);
  }

  #[test]
  fn a_low_moon_casts_a_longer_shadow_away_from_the_light() {
    let mut ridges = [[0.55; 5]; 160];
    ridges[80][0] = 0.25;
    let view = View::new(160, 90, Terrain::Alpine);
    let sample = |x, altitude, col| {
      let moon = super::super::Moon {
        x,
        altitude,
        ..super::super::moon(0, 0., 0.)
      };
      Sunlight::moonlit(&ridges, None, &view, &moon, 1.).light([100.; 3], col, 0, 0., 0.)[0]
    };
    assert!(sample(0.2, 12., 110) < sample(0.2, 12., 50));
    assert!(sample(0.8, 12., 110) > sample(0.8, 12., 50));
    assert_eq!(sample(0.4, 70., 110), sample(0.4, 70., 50));
  }

  #[test]
  fn peak_shadows_reverse_and_shorten_as_sun_rises() {
    let mut ridges = vec![[0.5; 5]; 160];
    ridges[80][0] = 0.2;
    let sample = |alt, hour, x| {
      Sunlight::new(
        &ridges,
        None,
        90,
        &View::new(160, 90, Terrain::Alpine),
        alt,
        hour,
        1.,
      )
      .light([100.; 3], x, 0, 0., 0.)[0]
    };
    assert!(sample(10., -1., 95) < sample(10., -1., 65));
    assert!(sample(10., 1., 95) > sample(10., 1., 65));
    assert_eq!(sample(70., -1., 95), 100.);
  }

  #[test]
  fn twilight_warms_exposed_snow_and_fades_under_clouds() {
    let sample = |alt, direct, depth, snow| {
      Sunlight::new(
        &[[0.2; 5]; 16],
        None,
        9,
        &View::new(16, 9, Terrain::Alpine),
        alt,
        -1.,
        direct,
      )
      .light([80.; 3], 4, 0, depth, snow)
    };
    let warm = sample(-1., 1., 0., 1.);
    assert!(warm[0] > warm[1] && warm[1] > warm[2]);
    assert!(warm[0] > sample(-1., 0.2, 0., 1.)[0]);
    assert_eq!(sample(-6., 1., 0., 1.), [80.; 3]);
    assert_eq!(sample(-1., 1., 0.2, 1.), [80.; 3]);
    assert_eq!(sample(-1., 1., 0., 0.), [80.; 3]);
  }
}
