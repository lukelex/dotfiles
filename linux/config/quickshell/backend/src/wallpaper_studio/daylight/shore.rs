//! Small scale cues around the waterline. Rasterize the occupied rectangle
//! once, then sample it in both the scene and the rippled reflection.
use super::{
  mix, noise, Color,
  Terrain::{self, *},
  View,
};

const INK: u8 = 1;
const SLATE: u8 = 2;
const RED: u8 = 3;
const RUST: u8 = 4;
const WHITE: u8 = 5;
const LIGHT: u8 = 6;
const WOOD: u8 = 7;
const STRAW: u8 = 8;
const PINE: u8 = 9;

pub(super) struct Shore {
  pixels: Vec<u8>,
  palette: [Color; 10],
  scale: f64,
  width: usize,
  left: isize,
  bottom: f64,
}

impl Shore {
  pub(super) fn new(
    terrain: Terrain,
    view: &View,
    w: usize,
    gain: Color,
    daylight: f64,
    side: f64,
  ) -> Option<Self> {
    // Local coordinates in the original 1600×900 drawing; y rises from
    // the foot of the object. Keep the buffer independent of panorama width.
    let (x, width, height, bottom) = match terrain {
      Lofoten => (883., 654., 117., 621.),
      Lagoon => (877., 610., 91., 549.),
      Highlands => (350., 302., 125., 666.),
      Dolomites => (186., 390., 158., 709.),
      Algonquin => (67., 431., 229., 585.),
      Alpine => (1090., 516., 198., 621.),
      Milford => (796., 91., 67., 657.),
      Fjord => (832., 96., 48., 648.),
      _ => return None,
    };
    let scale = w as f64 / (1600. * view.span);
    let left = ((x - 1600. * view.left) * scale).round() as isize;
    let width = (width * scale).ceil() as usize;
    let lit = |c: Color| std::array::from_fn(|i| c[i] * gain[i]);
    let mut s = Self {
      scale,
      width,
      left,
      bottom,
      pixels: vec![0; width * (height * scale).ceil() as usize],
      palette: [
        [0.; 3],
        lit([23., 32., 43.]),
        lit([62., 71., 77.]),
        lit([183., 54., 36.]).map(|v| v * (1. - side * 0.19)),
        lit([118., 39., 34.]).map(|v| v * (1. + side * 0.32)),
        lit([245., 228., 194.]),
        mix([251., 168., 72.], lit([41., 66., 75.]), daylight),
        lit([108., 83., 62.]),
        lit([207., 160., 92.]),
        lit([20., 49., 49.]),
      ],
    };
    match terrain {
      Lofoten => {
        s.poly(
          &[
            (0., 7.),
            (52., 12.),
            (108., 10.),
            (142., 21.),
            (570., 23.),
            (654., 1.),
            (21., 0.),
          ],
          INK,
        );
        for (x, y, size) in [
          (129., 26., 0.63),
          (218., 31., 0.84),
          (412., 39., 0.68),
          (551., 30., 0.81),
          (32., 10., 0.75),
          (158., 9., 1.03),
          (256., 7., 1.24),
          (382., 8., 1.15),
          (529., 12., 0.86),
        ] {
          for i in 0..5 {
            s.rect(x + 21. * size * i as f64, 0., 3. * size, y, INK);
          }
          s.cabin(x, y, size);
        }
      }
      Lagoon => {
        for (x, r) in [
          (9., 0.39),
          (61., 0.48),
          (130., 0.57),
          (222., 0.71),
          (336., 0.85),
          (467., 1.),
        ] {
          s.rect(x, 10. * r, 81., 2., WOOD);
          for n in 0..5 {
            s.rect(x + (10. + 22. * n as f64) * r, 0., 3. * r, 14. * r, INK);
          }
          s.rect(x, 12. * r, 116. * r, 4. * r, WOOD);
          s.rect(x + 17. * r, 16. * r, 68. * r, 19. * r, STRAW);
          s.rect(x + 26. * r, 16. * r, 31. * r, 20. * r, INK);
          s.poly(
            &[
              (x, 31. * r),
              (x + 31. * r, 67. * r),
              (x + 67. * r, 67. * r),
              (x + 104. * r, 31. * r),
            ],
            WOOD,
          );
          s.poly(
            &[
              (x, 31. * r),
              (x + 31. * r, 67. * r),
              (x + 67. * r, 67. * r),
              (x + 42. * r, 33. * r),
            ],
            STRAW,
          );
        }
      }
      Highlands => {
        // Kilchurn's roofless keep and broken curtain wall.
        s.poly(
          &[
            (18., 24.),
            (84., 36.),
            (164., 27.),
            (256., 23.),
            (299., 4.),
            (0., 0.),
          ],
          PINE,
        );
        s.poly(
          &[
            (61., 20.),
            (61., 93.),
            (66., 93.),
            (68., 108.),
            (76., 108.),
            (77., 97.),
            (109., 89.),
            (113., 99.),
            (122., 108.),
            (131., 91.),
            (132., 23.),
          ],
          SLATE,
        );
        s.poly(
          &[(61., 25.), (61., 91.), (76., 96.), (91., 89.), (91., 19.)],
          WOOD,
        );
        s.poly(
          &[
            (112., 21.),
            (114., 62.),
            (139., 55.),
            (151., 65.),
            (155., 54.),
            (186., 52.),
            (208., 81.),
            (235., 59.),
            (234., 20.),
          ],
          SLATE,
        );
        for x in [70., 85., 106., 119., 149., 182., 207., 222.] {
          s.rect(x, 36., 4., 12., INK);
          if x < 130. {
            s.rect(x, 67., 4., 9., INK);
          }
        }
      }
      Dolomites => {
        for x in [59., 84., 104., 291., 349., 361.] {
          s.pine(x, 16., 58. + noise(x as u32) * 80.);
        }
        // The refuge sits on the meadow, unlike Reine's cabins on pilings.
        s.palette[RED as usize] = lit([206., 179., 132.]);
        s.palette[RUST as usize] = lit([121., 84., 63.]);
        s.poly(
          &[
            (119., 5.),
            (152., 21.),
            (225., 20.),
            (266., 12.),
            (205., 6.),
          ],
          PINE,
        );
        s.cabin(146., 14., 0.94);
        s.rect(146., 9., 83., 5., SLATE);
      }
      Algonquin | Alpine => {
        let end = if terrain == Alpine { 516. } else { 431. };
        for i in 0..81 {
          let x = end * noise(211 + i);
          let slope = if terrain == Alpine {
            x / end
          } else {
            1. - x / end
          };
          s.pine(x, 0., (26. + 180. * slope) * (0.21 + 0.79 * noise(814 + i)));
        }
      }
      Milford => {
        s.poly(&[(5., 9.), (79., 9.), (64., 1.), (19., 1.)], INK);
        s.rect(45., 9., 1.5, 56., INK);
        s.poly(&[(14., 13.), (44., 59.), (44., 13.)], WHITE);
        s.poly(&[(49., 13.), (49., 52.), (71., 13.)], WHITE);
      }
      Fjord => {
        s.poly(&[(1., 9.), (91., 9.), (82., 1.), (16., 1.)], INK);
        s.rect(12., 9., 67., 13., WHITE);
        s.rect(28., 22., 42., 6., WHITE);
        s.rect(40., 28., 9., 9., RED);
        for i in 0..10 {
          s.rect(16. + 6. * i as f64, 14., 4., 4., LIGHT);
        }
      }
      _ => unreachable!(),
    }
    Some(s)
  }

  pub(super) fn sample(&self, col: usize, y: f64) -> Option<Color> {
    let x = (col as isize - self.left) as usize;
    if x >= self.width || y * 900. > self.bottom {
      return None;
    }
    let row = ((self.bottom - y * 900.) * self.scale) as usize;
    let &ink = self.pixels.get(row * self.width + x)?;
    (ink != 0).then(|| self.palette[ink as usize])
  }

  fn cabin(&mut self, x: f64, y: f64, r: f64) {
    let p = |a: f64, b: f64| (x + a * r, y + b * r);
    self.rect(x, y, 88. * r, 33. * r, RUST);
    self.poly(
      &[p(0., 0.), p(0., 33.), p(19., 54.), p(39., 33.), p(39., 0.)],
      RED,
    );
    self.poly(&[p(19., 54.), p(68., 54.), p(93., 31.), p(38., 31.)], INK);
    self.poly(
      &[
        p(-3., 31.),
        p(19., 56.),
        p(43., 31.),
        p(39., 30.),
        p(19., 51.),
        p(0., 30.),
      ],
      WHITE,
    );
    self.rect(x + 15. * r, y, 10. * r, 21. * r, INK);
    for a in [4., 28., 47., 61., 76.] {
      self.rect(x + a * r, y + 12. * r, 7. * r, 10. * r, WHITE);
      self.rect(x + (a + 1.2) * r, y + 13.2 * r, 4.6 * r, 7.6 * r, LIGHT);
    }
    self.rect(x + 56. * r, y + 46. * r, 6. * r, 14. * r, SLATE);
  }

  fn pine(&mut self, x: f64, y: f64, h: f64) {
    self.rect(x - h * 0.01, y, h * 0.02, h * 0.97, INK);
    for i in 0..13 {
      let a = i as f64 / 13.;
      let tip = y + h * (1. - 0.78 * a);
      let width = h * (0.025 + 0.102 * a);
      let limb = tip - h * (0.12 + 0.08 * a);
      let lean = (noise(x as u32 + i) - 0.5) * width;
      self.poly(
        &[
          (x - width + lean, limb),
          (x, tip),
          (x + width + lean, limb + h * 0.022),
          (x, limb + h * 0.045),
        ],
        PINE,
      );
    }
  }

  fn span(&mut self, row: usize, a: f64, b: f64, ink: u8) {
    let start = ((a * self.scale).round() as usize).min(self.width);
    let end = ((b * self.scale).round() as usize).min(self.width);
    if start < end {
      self.pixels[row * self.width + start..row * self.width + end].fill(ink);
    }
  }

  fn rect(&mut self, x: f64, y: f64, w: f64, h: f64, ink: u8) {
    let end = (((y + h) * self.scale).round() as usize).min(self.pixels.len() / self.width);
    for row in (y * self.scale).round() as usize..end {
      self.span(row, x, x + w, ink);
    }
  }

  // Pair intersections so gaps between gables and branches stay open.
  fn poly(&mut self, points: &[(f64, f64)], ink: u8) {
    let low = points.iter().map(|p| p.1).fold(f64::INFINITY, f64::min);
    let high = points.iter().map(|p| p.1).fold(0., f64::max);
    let end = ((high * self.scale).ceil() as usize).min(self.pixels.len() / self.width);
    for row in (low * self.scale) as usize..end {
      let y = (row as f64 + 0.5) / self.scale;
      let mut crossings = [0.; 16];
      let mut count = 0;
      let mut prev = points[points.len() - 1];
      for &(x1, y1) in points {
        let (x0, y0) = prev;
        if (y0 > y) != (y1 > y) {
          let x = x0 + (x1 - x0) * (y - y0) / (y1 - y0);
          crossings[count] = x;
          count += 1;
        }
        prev = (x1, y1);
      }
      crossings[..count].sort_unstable_by(f64::total_cmp);
      for span in crossings[..count].chunks_exact(2) {
        self.span(row, span[0], span[1], ink);
      }
    }
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn landmark_stays_on_the_same_bank_when_the_camera_widens() {
    for width in [1600, 3200] {
      let view = View::new(width, 900, Lofoten);
      let houses = Shore::new(Lofoten, &view, width as usize, [1.; 3], 1., 0.).unwrap();
      // Timber between the first window and the door.
      let x = 883 + 256 + 16 + (width as usize - 1600) / 2;
      assert_eq!(houses.sample(x, 0.66), Some(houses.palette[RED as usize]));
      assert_eq!(houses.sample(x, 0.5), None);
      assert_eq!(houses.sample(0, 0.66), None);
    }
  }
}
