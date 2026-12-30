//! Desert View, looking up the Colorado past Chuar Butte.
use super::{mix, noise, smooth, terrain::profile, texture, texture_line, Color};

// Outlines in the 1600 x 900 drawing. The far rim is almost level. The
// breaks in the nearer cliffs let us see several reaches of the river.
#[rustfmt::skip]
pub(super) fn ridges(x: f64) -> [f64; 5] {
  let x = 1600. * x;
  let u = x + 18000.;
  let edge = x.clamp(-800., 2400.);
  let rim = profile(edge, &[
    (-800., 289.), (-340., 274.), (-230., 302.), (52., 294.), (136., 281.),
    (238., 284.), (279., 299.), (614., 299.), (699., 315.), (1080., 311.),
    (1131., 301.), (1380., 300.), (1522., 287.), (1862., 295.), (2015., 325.),
    (2315., 314.), (2400., 302.),
  ]);
  let temples = profile(edge, &[
    (-800., 380.), (-300., 454.), (-102., 340.), (38., 337.), (49., 369.),
    (164., 409.), (201., 393.), (217., 349.), (268., 350.), (307., 412.),
    (530., 450.), (669., 353.), (755., 351.), (769., 390.), (835., 423.),
    (889., 427.), (911., 386.), (932., 382.), (940., 341.), (1065., 339.),
    (1072., 375.), (1120., 393.), (1207., 339.), (1354., 345.), (1440., 413.),
    (1678., 426.), (1737., 350.), (1944., 353.), (2060., 480.), (2400., 363.),
  ]);
  let chuar = profile(edge, &[
    (-800., 535.), (-566., 432.), (-550., 382.), (-353., 375.), (-332., 441.),
    (-196., 503.), (-104., 460.), (-89., 398.), (65., 396.), (77., 426.),
    (141., 448.), (198., 453.), (264., 413.), (277., 376.), (341., 369.),
    (371., 339.), (378., 301.), (418., 296.), (435., 271.), (440., 247.),
    (472., 240.), (543., 242.), (552., 249.), (600., 249.), (608., 298.),
    (634., 318.), (659., 324.), (668., 352.), (711., 393.), (756., 401.),
    (770., 439.), (824., 484.), (834., 525.), (927., 582.), (949., 615.),
    (1094., 680.), (1880., 638.), (1989., 497.), (2147., 472.), (2400., 558.),
  ]);
  let point = profile(edge, &[
    (-800., 463.), (-589., 555.), (-305., 573.), (-124., 500.), (204., 506.),
    (252., 525.), (275., 554.), (395., 567.), (406., 613.), (512., 659.),
    (546., 675.), (578., 759.), (683., 805.), (813., 800.), (886., 746.),
    (916., 713.), (994., 675.), (1017., 641.), (1119., 597.), (1133., 532.),
    (1192., 511.), (1265., 479.), (1280., 410.), (1328., 402.),
    (1359., 403.), (1371., 342.), (1541., 330.), (1584., 358.), (1699., 367.),
    (1718., 431.), (1830., 469.), (1919., 580.), (2146., 651.), (2400., 532.),
  ]);
  let ledge = profile(edge, &[
    (-800., 792.), (-493., 697.), (-281., 703.), (-126., 656.), (31., 661.),
    (65., 685.), (196., 702.), (209., 749.), (261., 778.), (398., 796.),
    (483., 861.), (709., 923.), (965., 881.), (1110., 820.), (1239., 807.),
    (1294., 775.), (1406., 770.), (1455., 746.), (1723., 690.), (2008., 791.),
    (2171., 837.), (2400., 632.),
  ]);
  std::array::from_fn(|k| {
    let d = k as f64;
    let rough = 5. * texture(u / 2., d) + 6. * texture(u / 11., d)
      + 9. * texture(u / 44., d) - 10.;
    let wing = smooth((x - edge).abs() / 220.) * (texture(u / 138., d) - 0.5);
    ([rim, temples, chuar, point, ledge][k] + (0.48 + d * 0.19) * rough
      + (38. + 34. * d) * wing) / 900.
  })
}

pub(super) struct Scene {
  side: f64,
  air: Color,
  rock: Vec<Bed>,
  water: [Color; 2],
  floor: [Color; 2],
  ledge: [Color; 2],
  juniper: Juniper,
  ink: [Color; 5],
}

struct Bed {
  shade: Color,
  sun: Color,
  exposure: f64,
}

impl Scene {
  pub(super) fn new(gain: Color, horizon: Color, side: f64, winter: f64) -> Self {
    let lit = |c: Color| std::array::from_fn(|i| c[i] * gain[i]);
    // Reuse the same sequence of beds on each wall, compressed by distance.
    // The pale limestone cap gives way to vermilion ledges and dark schist.
    let rock = (0..768)
      .map(|y| {
        let (sun, shade) = match y {
          0..=39 => ([253., 189., 124.], [105., 78., 108.]),
          40..=92 => ([236., 136., 79.], [92., 60., 93.]),
          93..=109 => ([248., 158., 82.], [99., 61., 89.]),
          110..=166 => ([204., 84., 54.], [77., 46., 78.]),
          167..=198 => ([236., 114., 56.], [90., 53., 79.]),
          199..=258 => ([189., 75., 46.], [67., 46., 77.]),
          259..=319 => ([218., 115., 65.], [86., 56., 79.]),
          320..=341 => ([243., 153., 86.], [101., 68., 87.]),
          342..=431 => ([171., 74., 49.], [55., 39., 69.]),
          _ => ([142., 62., 51.], [32., 31., 59.]),
        };
        let exposure = match y {
          0..=14 | 72..=97 | 160..=177 | 304..=325 | 419..=425 => 0.15,
          40..=44 | 107..=114 | 198..=208 | 342..=353 => -0.15,
          480.. => -0.27,
          _ => -0.02,
        };
        // Winter snow lingers on the limestone cap and projecting ledges.
        let dusting = winter
          * if y < 11 {
            0.83
          } else if exposure > 0. {
            0.32
          } else {
            0.
          };
        let sun = mix(sun, [255., 244., 234.], dusting);
        let shade = mix(shade, [154., 173., 203.], dusting);
        let band = 0.90 + 0.14 * noise(y / 7) + 0.065 * noise(y + 271);
        Bed {
          shade: lit(shade).map(|v| v * band),
          sun: lit(sun).map(|v| v * band),
          exposure,
        }
      })
      .collect();
    Self {
      side,
      air: mix(lit([140., 163., 211.]), horizon, 0.35),
      rock,
      water: [lit([38., 79., 98.]), lit([147., 211., 204.])],
      floor: [lit([47., 38., 68.]), lit([226., 152., 97.])],
      ledge: [lit([30., 27., 45.]), lit([215., 102., 61.])],
      juniper: Juniper::draw(),
      ink: [
        [0.; 3],
        lit([32., 26., 37.]),
        lit([19., 34., 39.]),
        lit([41., 58., 49.]),
        lit([102., 105., 60.]),
      ],
    }
  }

  pub(super) fn tree(&self, y: f64) -> impl Fn(f64) -> Option<Color> + '_ {
    let sample = self.juniper.row(y * 900.);
    move |x| sample(x * 1600.).map(|ink| self.ink[ink])
  }

  pub(super) fn row(&self, y: f64) -> impl FnMut(f64, usize, f64) -> Color + '_ {
    let y = y * 900.;
    let mut cracks = texture_line(y / 27.);
    let mut ribs = texture_line(y / 81.);
    let mut grain = texture_line(y / 3.);
    let mut gravel = texture_line(y / 12.);
    let (channel, width) = river(y);
    let shelf = profile(
      y,
      &[
        (0., 1600.),
        (558., 1130.),
        (599., 934.),
        (621., 904.),
        (629., 864.),
        (662., 848.),
        (673., 775.),
        (721., 679.),
        (730., 635.),
        (785., 576.),
      ],
    );
    let mist = 0.09 + 0.4 * smooth((721. - y) / 220.);
    let water = mix(
      self.water[0],
      self.water[1],
      0.62 + 0.1 * texture(4., y * 0.76),
    );
    // Gullies flare out on the talus slopes between vertical cliffs.
    let spread = profile(
      y,
      &[
        (0., 1.),
        (295., 1.04),
        (336., 1.26),
        (366., 1.30),
        (400., 1.62),
        (440., 1.7),
        (482., 2.09),
        (524., 2.17),
        (646., 2.78),
        (900., 3.53),
      ],
    );
    let scale = [1., 1., 1. / spread, 1. / (0.72 + spread * 0.15)];
    let beds = [
      (y - 289.) * 3.8,
      (y - 337.) * 2.04,
      y - 235.,
      (y - 336.) * 1.07,
    ];
    let haze = [0.8, 0.56, 0.09, 0.025];
    let direction = 0.35 + self.side * 0.72;
    move |x, k, depth| {
      let x = x * 1600.;
      let chip = if k > 1 || y > 490. {
        grain((x + 18000.) * 0.42) - 0.5
      } else {
        0.
      };
      if k == 4 {
        let slab = ribs((x + 18000. + 0.25 * y) / 54.);
        let edge = cracks((x + 18000.) / 11.) + chip * 0.38;
        let cut = slab + 0.22 * edge;
        let top = smooth(3. + 6. * cut - depth * 236.);
        let light = smooth((cut - 0.59) * 8.) * 0.12;
        return mix(
          self.ledge[0],
          self.ledge[1],
          light + top * (0.38 + edge * 0.25 + chip * 0.15),
        );
      }
      // Project the two near headlands in opposite directions, with a
      // continuous transition across the dark notch below the river.
      let mut u = (x - [0., 1000., 476., 1480.][k]) * scale[k] + 18000. + 1000. * k as f64;
      if k == 3 {
        u += (1220. * (scale[k] - 1.) - 58.) * smooth((970. - x) / 490.);
      }
      let fissure = cracks(u * 0.21 + 0.16 * chip) - 0.5;
      let fold = ribs(u * 0.038 + 0.11 * fissure) - 0.5;
      // The shelf at the foot of Chuar projects across the distant bend.
      if k <= 2
        && y > 490.
        && ((k == 1 && y > 520. + 27. * fold + 15. * fissure + 6. * chip)
          || (x > shelf + 35. * fold + 16. * fissure + 6. * chip && x < 1320.))
      {
        let bar = gravel((x + y * 1.7 + 18000.) * 0.027);
        let bank = (x - channel).abs() - width + 4. * chip + 8. * (bar - 0.5);
        if bank < 0. {
          return mix(water, self.water[0], 0.38 * bar + 0.16 * chip);
        }
        let light = 0.05 + 0.19 * bar + 0.1 * chip;
        let sand = smooth((14. * bar - bank - 6.) * 0.58);
        return mix(
          mix(self.floor[0], self.floor[1], light + 0.5 * sand),
          self.air,
          mist,
        );
      }
      let detail = 12. * fold + 4. * fissure + 1.5 * chip;
      let (relief, normal) = face(u + detail, k);
      let z = relief + detail;
      let bed = (beds[k] - z) as usize;
      let bed = &self.rock[bed.min(self.rock.len() - 1)];
      let light =
        0.53 + normal * direction + z * 0.005 + fold * 0.34 + fissure * 0.23 + chip * 0.11;
      let top = smooth(1. - depth * 85.);
      let light = light + bed.exposure - 0.27 * smooth((depth - 0.31) * 5.);
      let light = smooth(light) * 0.68 + 0.32 * smooth((light - 0.46) * 8.);
      let color = mix(bed.shade, bed.sun, light + top * (1. - light) * 0.58);
      mix(
        color,
        self.air,
        haze[k] + depth * [0.5, 0.21, 0.23, 0.06][k],
      )
    }
  }
}

// Profile across the fluted front of the butte. As the foot spreads out
// these corners pull the strata down and divide the lit and shaded faces.
fn face(u: f64, k: usize) -> (f64, f64) {
  let p = u - 20000.;
  if k == 2 && (-168. ..182.).contains(&p) {
    let (a, z, slope) = match p {
      x if x < -102. => (-168., -8., 0.24),
      x if x < -76. => (-102., 8., -0.55),
      x if x < 13. => (-76., -6., 0.23),
      x if x < 101. => (13., 14., -0.11),
      x if x < 134. => (101., 4., -0.45),
      x if x < 147. => (134., -11., 0.35),
      _ => (147., -6., -0.18),
    };
    return (z + (p - a) * slope, -slope);
  }
  let x = u * [1. / 39., 1. / 65., 1. / 99., 1. / 125.][k];
  let i = x as u32;
  let a = noise(i);
  let slope = noise(i + 1) - a;
  ((a + slope * (x - i as f64) - 0.5) * 23., -slope * 0.73)
}

// Sample both sides of the scanline to round the bends. On shallow
// diagonals the same stretch of water covers more of the scanline.
fn river(y: f64) -> (f64, f64) {
  let channel = |y| {
    profile(
      y,
      &[
        (490., 1240.),
        (548., 1139.),
        (579., 1083.),
        (609., 945.),
        (624., 856.),
        (649., 788.),
        (664., 798.),
        (700., 904.),
        (720., 899.),
        (738., 814.),
        (754., 657.),
        (782., 536.),
        (900., 536.),
      ],
    )
  };
  let a = channel(y - 7.);
  let b = channel(y + 7.);
  (
    (a + b + 2. * channel(y)) * 0.25,
    (10. + (b - a).abs() * 0.28) * (y - 403.) / 360.,
  )
}

// One indexed patch of the near rim. Paint the crooked limbs first, then
// short sprays of needles at their tips, leaving daylight between them.
const WIDTH: usize = 384;
const HEIGHT: usize = 320;
struct Juniper(Vec<u8>);

impl Juniper {
  fn row(&self, y: f64) -> impl Fn(f64) -> Option<usize> + '_ {
    let row = self
      .0
      .chunks_exact(WIDTH)
      .nth((y as usize).wrapping_sub(459));
    move |x| {
      let ink = *row?.get((x as usize).wrapping_sub(1210))?;
      (ink > 0).then_some(ink as usize)
    }
  }

  fn dab(&mut self, x: f64, y: f64, r: f64, ink: u8) {
    for j in (y - r) as usize..((y + r).ceil() as usize).min(HEIGHT) {
      let w = (r * r - (j as f64 - y).powi(2)).max(0.).sqrt();
      let left = ((x - w) as usize).min(WIDTH);
      let right = ((x + w).ceil() as usize).min(WIDTH);
      self.0[j * WIDTH + left..j * WIDTH + right].fill(ink);
    }
  }

  fn limb(&mut self, (x, y, r): (f64, f64, f64), (a, b, s): (f64, f64, f64)) {
    let n = (x - a).hypot(y - b).ceil() as usize;
    for i in 0..=n {
      let t = i as f64 / n.max(1) as f64;
      self.dab(x + t * (a - x), y + t * (b - y), r + t * (s - r), 1);
    }
  }

  fn draw() -> Self {
    let mut tree = Self(vec![0; WIDTH * HEIGHT]);
    #[rustfmt::skip]
    let limbs: &[&[_]] = &[
      &[(278., 299., 10.), (239., 271., 14.), (249., 227., 11.), (226., 196., 10.),
        (186., 182., 9.), (157., 143., 6.), (170., 108., 4.), (146., 65., 2.)],
      &[(239., 271., 7.), (208., 250., 5.), (190., 221., 3.), (130., 207., 1.)],
      &[(226., 196., 6.), (214., 148., 4.), (245., 137., 3.), (255., 97., 1.)],
      &[(249., 227., 7.), (271., 211., 5.), (277., 186., 4.), (318., 158., 2.)],
      &[(271., 211., 4.), (312., 209., 3.), (317., 193., 1.)],
      &[(186., 182., 5.), (147., 169., 4.), (114., 172., 3.), (69., 151., 2.)],
      &[(157., 143., 4.), (112., 122., 3.), (102., 91., 1.)],
      &[(170., 108., 3.), (192., 83., 2.), (208., 79., 1.)],
    ];
    for limb in limbs {
      for pair in limb.windows(2) {
        tree.limb(pair[0], pair[1]);
      }
    }
    let mut seed = 47;
    let mut rand = || {
      seed += 1;
      noise(seed)
    };
    for limb in limbs {
      let &(x, y, r) = limb.last().unwrap();
      for _ in 0..9 {
        let dx = (rand() - 0.56) * 79.;
        let dy = (rand() - 0.9) * 51.;
        let fork = (x + dx * 0.6, y + dy * 0.32, 0.92);
        tree.limb((x, y, r), fork);
        tree.limb(fork, (x + dx, y + dy, 0.6));
        let shade = rand() * 0.77 - dy * 0.012;
        for _ in 0..38 {
          let a = (rand() - 0.5) * 31.;
          let b = (rand() - 0.5) * 19.;
          let ink = 2 + (shade + rand() * 0.9 - b * 0.092).clamp(0., 2.) as u8;
          tree.dab(x + dx + a, y + dy + b, rand() * 3.5 + 0.65, ink);
        }
      }
    }
    tree
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  fn sample(scene: &Scene, x: f64, y: f64) -> Color {
    let x = x / 1600.;
    let y = y / 900.;
    let heights = ridges(x);
    let k = heights.iter().rposition(|&h| h <= y).unwrap();
    scene.row(y)(x, k, y - heights[k])
  }

  #[test]
  fn sunlight_switches_faces_of_chuar() {
    let left = Scene::new([1.; 3], [220.; 3], -1., 0.);
    let right = Scene::new([1.; 3], [220.; 3], 1., 0.);
    let red = |scene: &Scene, start: i32| {
      (start..start + 30)
        .map(|x| sample(scene, x as f64, 310.)[0])
        .sum::<f64>()
        / 30.
    };
    assert!(red(&left, 440) > red(&right, 440) + 20.);
    assert!(red(&right, 553) > red(&left, 553) + 20.);
  }

  #[test]
  fn winter_coats_the_cap_and_leaves_the_lower_walls_bare() {
    let dry = Scene::new([1.; 3], [220.; 3], 0., 0.);
    let snow = Scene::new([1.; 3], [220.; 3], 0., 1.);
    assert!(snow.rock[4].shade[2] > dry.rock[4].shade[2]);
    assert_eq!(snow.rock[360].sun, dry.rock[360].sun);
  }

  #[test]
  fn river_passes_behind_the_butte() {
    let scene = Scene::new([1.; 3], [220.; 3], 0., 0.);
    for (y, exposed) in [(595., true), (653., false), (742., true)] {
      let (x, _) = river(y);
      let [r, g, _] = sample(&scene, x, y);
      assert_eq!(g > r, exposed);
    }
  }

  #[test]
  fn juniper_fits_the_patch_and_meets_the_rim() {
    let tree = Juniper::draw();
    for (i, row) in tree.0.chunks_exact(WIDTH).enumerate() {
      assert_eq!((row[0], row[WIDTH - 1]), (0, 0));
      if i == 0 || i == HEIGHT - 1 {
        assert!(row.iter().all(|&ink| ink == 0));
      }
    }
    // The trunk crosses the ridge before its end disappears into the rock.
    assert!((1450..1490).any(|col| {
      let x = col as f64;
      tree.row(ridges(x / 1600.)[4] * 900.)(x) == Some(1)
    }));
  }
}
