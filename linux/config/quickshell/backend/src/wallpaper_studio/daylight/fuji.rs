//! Lake Kawaguchiko. The far shore and cone are in landscape coordinates;
//! the overhanging cherry is anchored to the near edge of the frame.
use super::{mix, noise, season::Season, smooth, terrain::profile, texture, texture_line, Color};

const SUMMIT: f64 = 0.575;

pub(super) fn ridges(x: f64) -> [f64; 5] {
  let u = x + 12.;
  let rough = |layer| {
    (texture(u * 37., layer) - 0.5) * 0.016
      + (texture(u * 137., layer) - 0.5) * 0.008
      + (texture(u * 651., layer) - 0.5) * 0.004
  };
  let rim = profile(
    x.clamp(0., 1.),
    &[
      (0., 0.64),
      (0.21, 0.53),
      (0.33, 0.449),
      (0.42, 0.363),
      (0.477, 0.29),
      (0.538, 0.189),
      (0.547, 0.181),
      (0.554, 0.184),
      (0.568, 0.188),
      (0.58, 0.181),
      (0.598, 0.184),
      (0.608, 0.175),
      (0.623, 0.192),
      (0.669, 0.273),
      (0.736, 0.36),
      (0.807, 0.433),
      (0.91, 0.506),
      (1., 0.547),
    ],
  );
  // The foothills overlap in opposite directions. Extend their ends into
  // the panorama, keeping the summit as the only high point.
  let hill = |k| (texture(u * 8., k) - 0.5) * 0.063 + rough(k);
  let trees = texture(u * 490., 8.) * texture(u * 115., 9.);
  [
    rim + rough(0.) * 0.46,
    0.574 - 0.169 * smooth((0.49 - x) / 0.45) - 0.091 * smooth((x - 0.56) / 0.29) + hill(1.),
    0.62 - 0.10 * smooth((0.35 - x) / 0.32) - 0.21 * smooth((x - 0.48) / 0.54) + hill(2.),
    0.678 - 0.124 * smooth((0.51 - x) / 0.42) - 0.065 * smooth((x - 0.66) / 0.21) + hill(3.) * 0.58
      - 0.009 * trees,
    0.76 - 0.207 * smooth((x - 0.69) / 0.32) - 0.084 * smooth((0.31 - x) / 0.24) + hill(4.) * 0.62
      - 0.034 * trees,
  ]
}

pub(super) struct Scene {
  rock: [Color; 2],
  snow: [Color; 2],
  hills: [Color; 4],
  horizon: Color,
  side: f64,
  snowline: f64,
  walls: Color,
  window: Color,
  cherry: Cherry,
  palette: [Color; 6],
}

impl Scene {
  pub(super) fn silver_snow(&mut self, strength: f64) {
    super::sunlight::silver_snow(&mut self.snow, strength);
  }

  pub(super) fn grade(&mut self, cover: f64) {
    let grade = |c| super::clouds::grade(c, cover);
    self.rock = self.rock.map(grade);
    self.snow = self.snow.map(grade);
    self.hills = self.hills.map(grade);
    self.horizon = grade(self.horizon);
    self.walls = grade(self.walls);
    self.window = grade(self.window);
    self.palette = self.palette.map(grade);
  }

  pub(super) fn new(
    width: usize,
    height: usize,
    season: &Season,
    gain: Color,
    horizon: Color,
    gold: f64,
    side: f64,
    day: f64,
    snowpack: f64,
  ) -> Self {
    let lit = |c: Color| std::array::from_fn(|i| c[i] * gain[i]);
    let foliage = |c, depth| season.foliage(lit(c), depth, 0.69, gain);
    let leaves = foliage([40., 90., 68.], 1.);
    let cluster = |shade, pink| mix(leaves.map(|v| v * shade), lit(pink), season.bloom);
    Self {
      rock: [lit([47., 61., 105.]), lit([111., 132., 171.])],
      snow: [
        lit([139., 167., 210.]),
        mix(lit([255., 251., 238.]), [255., 162., 121.], gold * 0.85),
      ],
      hills: [
        foliage([91., 121., 152.], 0.19),
        foliage([53., 96., 120.], 0.39),
        foliage([31., 72., 87.], 0.69),
        foliage([15., 47., 57.], 1.),
      ],
      snowline: super::Terrain::Fuji.snowline() + season.snow_shift + snowpack * 0.09,
      side,
      horizon,
      walls: lit([221., 206., 189.]),
      window: mix([255., 173., 84.], lit([73., 90., 107.]), day),
      cherry: Cherry::draw(width, height, season.winter),
      palette: [
        [0.; 3],
        lit([50., 36., 50.]),
        cluster(0.56, [151., 72., 105.]),
        cluster(0.91, [217., 121., 153.]),
        cluster(1.27, [253., 176., 194.]),
        cluster(1.7, [255., 224., 220.]),
      ],
    }
  }

  pub(super) fn branch(&self, row: usize) -> impl Fn(usize) -> Option<Color> + '_ {
    let w = self.cherry.width;
    let line = self
      .cherry
      .pixels
      .get(row * w..row * w + w)
      .unwrap_or_default();
    move |col| {
      let &ink = line.get(col)?;
      (ink != 0).then(|| self.palette[ink as usize])
    }
  }

  // All gullies fan out from the crater. Vary their width and bend down
  // the slope. The reflected row uses the same coordinates and palette.
  pub(super) fn row(&self, y: f64) -> impl FnMut(f64, usize, f64, f64) -> Color + '_ {
    let spread = 1. / (y - 0.082).max(0.07);
    let haze = smooth((y - 0.26) / 0.37) * 0.62;
    let mut folds = texture_line(y * 11.);
    let mut cuts = texture_line(y * 39.);
    let mut grain = texture_line(y * 211.);
    let mut woods = texture_line(y * 96.);
    move |x, k, depth, surface| {
      if k == 0 {
        let radius = (x - SUMMIT) * spread;
        let u = radius + 2.;
        let fine = grain(u * 261.) - 0.5;
        let cut = cuts(u * 72.) - 0.5;
        let axis = u + 0.024 * cut + 0.008 * fine;
        let fold = folds(axis * 18.) - 0.5;
        let face = 0.46 + self.side * (radius * 1.35 + 0.38 * cut) + 0.67 * fold;
        let light = smooth(face) * 0.68 + 0.24 * smooth((face - 0.5) * 13.) + 0.08 * (cut + 0.5);
        let rock = mix(self.rock[0], self.rock[1], light);
        let snow = mix(self.snow[0], self.snow[1], light);
        let drift = 0.19 * fold + 0.121 * cut + 0.046 * fine;
        let cover = smooth(0.5 + (self.snowline - surface + drift) * 108.);
        return mix(mix(rock, snow, cover), self.horizon, haze);
      }
      let patch = woods((x + 12.) * 128.);
      let mist = smooth(depth / 0.105) * [0., 0.36, 0.25, 0.11, 0.03][k];
      let forest = self.hills[k - 1].map(|v| v * (0.96 + 0.08 * patch));
      let mut c = mix(forest, self.horizon, mist);
      if k == 3 && (0.684..0.719).contains(&surface) {
        c = self.village(c, x, surface);
      }
      c
    }
  }

  // Two staggered streets. Only occasional windows catch the light.
  fn village(&self, mut c: Color, x: f64, y: f64) -> Color {
    for (spacing, bank) in [(211., 0.707), (128., 0.716)] {
      let lot = (x + 12.) * spacing;
      let seed = lot as u32;
      if noise(seed / 7) < 0.37 || noise(seed + 11) < 0.22 {
        continue;
      }
      let edge = (lot.fract() - 0.36 - 0.28 * noise(seed)).abs();
      let width = 0.16 + 0.23 * noise(seed + 56);
      let base = bank - 0.006 * noise(seed + 36);
      let roof = base - 0.005 - 0.008 * noise(seed + 25) + 0.013 * (edge - 0.46 * width).max(0.);
      if edge > width || y <= roof || y >= base {
        continue;
      }
      let window = (lot * 4.).fract() < 0.44 && (base - y) < 0.003 && noise(seed + 190) > 0.45;
      if y - roof < 0.0026 {
        c = self.hills[3];
      } else if window {
        c = mix(c, self.window, 0.81);
      } else {
        c = mix(c, self.walls, 0.14 + 0.45 * noise(seed + 74));
      }
    }
    c
  }
}

// A small indexed corner, one byte per covered pixel. Paint each twig once
// instead of testing the whole tree for every sample of the lake and sky.
struct Cherry {
  pixels: Vec<u8>,
  width: usize,
  scale: f64,
}

impl Cherry {
  fn dab(&mut self, x: f64, y: f64, r: f64, ink: u8) {
    let (x, y, r) = (x * self.scale, y * self.scale, (r * self.scale).max(0.62));
    let end = ((y + r).ceil() as usize).min(self.pixels.len() / self.width);
    for row in (y - r) as usize..end {
      let half = (r * r - (row as f64 + 0.5 - y).powi(2)).max(0.).sqrt();
      let start = ((x - half).round() as usize).min(self.width);
      let stop = ((x + half).round() as usize).min(self.width);
      let offset = row * self.width;
      self.pixels[offset + start..offset + stop].fill(ink);
    }
  }

  fn stem(&mut self, (x, y, r): (f64, f64, f64), (a, b, s): (f64, f64, f64)) {
    // On thicker limbs, overlapping at every pixel mostly repaints bark.
    let stride = (r.min(s) * self.scale * 0.32).max(0.66);
    let steps = ((a - x).hypot(b - y) * self.scale / stride).ceil() as usize;
    for i in 0..=steps {
      let t = i as f64 / steps.max(1) as f64;
      self.dab(x + (a - x) * t, y + (b - y) * t, r + (s - r) * t, 1);
    }
  }

  fn draw(w: usize, h: usize, winter: f64) -> Self {
    let scale = 0.86 * (w as f64 / 1600.).min(h as f64 / 900.);
    let width = (690. * scale).ceil() as usize;
    let mut tree = Self {
      width,
      scale,
      pixels: vec![0; width * (460. * scale).ceil() as usize],
    };
    let limbs: &[&[_]] = &[
      &[
        (-20., 190., 26.),
        (69., 133., 18.),
        (135., 125., 13.),
        (199., 93., 10.),
        (252., 87., 8.),
        (339., 40., 6.),
        (430., 22., 4.),
        (475., -6., 2.),
      ],
      &[
        (69., 133., 14.),
        (132., 175., 9.),
        (230., 176., 5.),
        (286., 205., 2.),
        (355., 198., 0.6),
      ],
      &[(132., 175., 6.), (157., 230., 3.), (225., 273., 0.8)],
      &[(199., 93., 8.), (181., 38., 6.), (127., -20., 4.)],
      &[
        (339., 40., 5.),
        (412., 86., 3.),
        (487., 87., 2.),
        (561., 128., 0.7),
      ],
      &[(412., 86., 2.), (437., 139., 1.), (464., 155., 0.5)],
      &[
        (-10., 235., 7.),
        (57., 256., 4.),
        (82., 304., 2.),
        (143., 350., 0.6),
      ],
    ];
    for limb in limbs {
      for pair in limb.windows(2) {
        tree.stem(pair[0], pair[1]);
      }
    }
    let mut seed = 51;
    let mut rand = || {
      seed += 1;
      noise(seed)
    };
    for limb in limbs {
      for pair in limb.windows(2) {
        let [(x, y, r), (end_x, end_y, _)] = [pair[0], pair[1]];
        for _ in 0..5 {
          let t = rand();
          let x = x + t * (end_x - x);
          let y = y + t * (end_y - y);
          let dx = 93. * (rand() - 0.22);
          let dy = 134. * (rand() - 0.48);
          let (a, b) = (x + dx, y + dy);
          let fork = (x + dx * 0.58 + dy * 0.14, y + dy * 0.58 - dx * 0.14, 0.94);
          tree.stem((x, y, r.min(1.9)), fork);
          tree.stem(fork, (a, b, 0.38));
          tree.stem(fork, (a + dy * 0.37, b - dx * 0.44, 0.33));
          for _ in 0..8 {
            let cx = a + 54. * (rand() - 0.5);
            let cy = b + 40. * (rand() - 0.5);
            let shade = rand() * 0.77 + 0.17 - (cy - b) * 0.023;
            // Consume the same samples as leaves drop, keeping the twigs fixed.
            let bare = rand() < winter;
            for _ in 0..17 {
              let dx = (rand() - 0.5) * 32.;
              let dy = (rand() - 0.5) * 24.;
              let ink = 2 + ((shade + rand() * 0.56 - dy * 0.028) * 2.7).clamp(0., 3.) as u8;
              let size = 1.1 + 4.6 * rand();
              if !bare {
                tree.dab(cx + dx, cy + dy, size, ink);
              }
            }
          }
        }
      }
    }
    tree
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn leaves_fall_without_moving_the_branch() {
    for (w, h) in [(384, 216), (540, 960), (2560, 720)] {
      let spring = Cherry::draw(w, h, 0.);
      let winter = Cherry::draw(w, h, 1.);
      assert!(spring.pixels.len() < w * h / 6);
      assert!(spring
        .pixels
        .chunks(spring.width)
        .all(|row| row.last() == Some(&0)));
      assert!(spring
        .pixels
        .iter()
        .rev()
        .take(spring.width)
        .all(|&ink| ink == 0));
      assert!(spring.pixels.iter().any(|&p| p > 1));
      assert!(winter.pixels.contains(&1));
      for (&leaf, &twig) in spring.pixels.iter().zip(&winter.pixels) {
        assert!(twig <= 1 && (leaf > 1 || leaf == twig));
      }
    }
  }

  #[test]
  fn sun_switches_faces_and_summer_exposes_the_rock() {
    let sample = |side, date, x| {
      let season = Season::new(super::super::Terrain::Fuji, date).unwrap();
      let scene = Scene::new(384, 216, &season, [1.; 3], [220.; 3], 0., side, 1., 0.);
      let mut row = scene.row(0.26);
      row(x, 0, 0.03, 0.26)[0]
    };
    for offset in [-0.06, 0.06] {
      let x = SUMMIT + offset;
      let side = offset.signum();
      let lit = sample(side, "", x);
      assert!(lit > sample(-side, "", x));
      assert!(lit > sample(side, "2026-07-20", x));
    }
  }
}
