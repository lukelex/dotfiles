use super::{mix, noise, ridge, smooth, texture, Color};

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Terrain {
  Alpine,
  Seychelles,
  Dunes,
  Iguazu,
  Pillars,
  Lofoten,
  Fuji,
  Iceland,
  Lagoon,
  Dolomites,
  Milford,
  Highlands,
  Tuscany,
  Patagonia,
  Algonquin,
  Fjord,
  Glacier,
  Bamboo,
  Canyon,
}
use Terrain::*;

// Each profile is a handful of control points along the same five depth
// layers as Alpine lake. Add smaller ridges after shaping the silhouette.
fn profile(x: f64, points: &[(f64, f64)]) -> f64 {
  for pair in points.windows(2) {
    let [(a, b), (c, d)] = [pair[0], pair[1]];
    if x <= c {
      return b + (d - b) * (x - a) / (c - a);
    }
  }
  points.last().unwrap().1
}

fn lit(rgb: Color, gain: Color) -> Color {
  std::array::from_fn(|i| rgb[i] * gain[i])
}

impl Terrain {
  pub(super) fn new(id: &str) -> Self {
    match id {
      "scene:anse" => Seychelles,
      "scene:sossusvlei" => Dunes,
      "scene:iguazu" => Iguazu,
      "scene:zhangjiajie" => Pillars,
      "scene:lofoten" => Lofoten,
      "scene:fuji" => Fuji,
      "scene:reynisfjara" => Iceland,
      "scene:bora-bora" => Lagoon,
      "scene:dolomites" => Dolomites,
      "scene:milford" => Milford,
      "scene:highlands" => Highlands,
      "scene:tuscany" => Tuscany,
      "scene:patagonia" => Patagonia,
      "scene:algonquin" => Algonquin,
      "scene:geiranger" => Fjord,
      "scene:jokulsarlon" => Glacier,
      "scene:arashiyama" => Bamboo,
      "scene:grand-canyon" => Canyon,
      _ => Alpine,
    }
  }

  pub(super) fn shore(self) -> f64 {
    match self {
      Lofoten => 0.69,
      Fuji => 0.72,
      Iceland => 0.62,
      Lagoon => 0.61,
      Milford => 0.73,
      Highlands => 0.74,
      Tuscany => 1.,
      Patagonia => 0.76,
      Algonquin => 0.65,
      Fjord => 0.72,
      Glacier => 0.64,
      Canyon | Bamboo => 1.,
      Dolomites => 0.86,
      Alpine => 0.79,
      Seychelles => 0.56,
      Dunes | Pillars | Iguazu => 1.,
    }
  }

  pub(super) fn base(self) -> Color {
    match self {
      Lofoten => [22., 54., 80.],
      Dunes => [132., 78., 64.],
      Iceland => [30., 38., 53.],
      Lagoon => [9., 94., 77.],
      Milford => [9., 62., 56.],
      Highlands => [75., 87., 48.],
      Tuscany => [138., 126., 54.],
      Patagonia => [38., 58., 78.],
      Algonquin => [12., 62., 48.],
      Fjord => [14., 57., 68.],
      Glacier => [30., 72., 99.],
      Bamboo => [42., 83., 48.],
      Canyon => [151., 57., 43.],
      Dolomites => [22., 62., 59.],
      _ => [12., 68., 76.],
    }
  }

  pub(super) fn snowline(self) -> f64 {
    match self {
      Lofoten => 0.48,
      Fuji => 0.35,
      Dolomites => 0.27,
      Alpine => 0.41,
      Patagonia => 0.36,
      Fjord => 0.25,
      Glacier => 0.5,
      _ => 0.,
    }
  }

  pub(super) fn ridges(self, x: f64) -> [f64; 5] {
    // Continue the silhouettes beyond the original canvas. Match the
    // elevation at each edge, then introduce new ridges, never mirrored tiles.
    if matches!(
      self,
      Highlands | Tuscany | Algonquin | Patagonia | Fjord | Glacier | Bamboo | Canyon
    ) {
      return self.panorama(x);
    }
    if !(0. ..=1.).contains(&x) {
      let edge = x.clamp(0., 1.);
      let heights = self.ridges(edge);
      let distance = (x - edge).abs();
      return std::array::from_fn(|k| {
        let layer = k as u32;
        let start = 1. + edge * 2.;
        let relief = ridge(start + distance, layer) - ridge(start, layer) + 0.42 * distance;
        let wing = match self {
          Iceland if edge == 0. => heights[k] + 0.06 * distance,
          Iceland | Lagoon | Seychelles => 0.49 + 0.052 * k as f64,
          _ => 0.22 + 0.085 * k as f64,
        };
        (heights[k] + (wing - heights[k]) * smooth(distance / 0.36) + relief * 0.65).max(0.055)
      });
    }
    let edge = (2. * x - 1.).abs();
    std::array::from_fn(|k| {
      let h = ridge(x, k as u32);
      if self == Alpine {
        return h;
      }
      let detail = h - (0.39 + 0.082 * k as f64 - 0.21 * edge) - 0.145;
      let d = k as f64;
      match self {
        Seychelles => 0.49 + 0.038 * d + 0.48 * (x - 0.43).abs() + 0.44 * detail,
        Dunes => 0.44 + 0.058 * d - 0.14 * edge + detail * 0.54,
        Iguazu => 0.35 + 0.036 * d - 0.13 * edge + detail * 0.57,
        Pillars => h + 0.04,
        Lofoten => match k {
          0 => 0.51 - 0.24 * edge + detail,
          1 => {
            profile(
              x,
              &[
                (0., 0.41),
                (0.1, 0.26),
                (0.15, 0.31),
                (0.19, 0.23),
                (0.21, 0.22),
                (0.24, 0.105),
                (0.255, 0.18),
                (0.28, 0.27),
                (0.34, 0.32),
                (0.42, 0.55),
                (0.55, 0.58),
                (0.69, 0.32),
                (0.74, 0.4),
                (0.81, 0.21),
                (0.84, 0.16),
                (0.94, 0.38),
                (1., 0.32),
              ],
            ) + detail * 0.92
          }
          2 => 0.7 - 0.31 * edge + detail * 0.8,
          3 => 0.76 - 0.2 * edge + detail * 0.6,
          _ => 0.82 - 0.21 * edge + detail * 0.35,
        },
        Fuji if k == 0 => {
          let radius = ((x - 0.57).abs() - 0.035).max(0.);
          0.19 + 0.54 * (1. - (-4.1 * radius).exp()) + detail * 0.19
        }
        Fuji if k == 4 => {
          let mut canopy: f64 = 0.96;
          for (cx, cy, r) in [
            (0.01, 0.52, 0.09),
            (0.097, 0.60, 0.061),
            (0.158, 0.66, 0.05),
            (0.945, 0.67, 0.064),
            (1., 0.62, 0.074),
          ] {
            let arc = r * r - (x - cx).powi(2);
            if arc > 0. {
              canopy = canopy.min(cy - 1.12 * arc.sqrt());
            }
          }
          canopy + detail * 0.24 + 0.03 * texture(x * 154., 3.)
        }
        Fuji => 0.47 + d * 0.063 - 0.12 * edge + detail * 0.55,
        Iceland if k == 0 => 0.68 - 0.32 * x.powi(5) + detail * 0.3,
        Iceland if k == 1 => {
          profile(
            x,
            &[
              (0., 0.71),
              (0.48, 0.66),
              (0.506, 0.56),
              (0.516, 0.53),
              (0.521, 0.39),
              (0.53, 0.32),
              (0.535, 0.43),
              (0.546, 0.45),
              (0.55, 0.59),
              (0.56, 0.66),
              (0.60, 0.65),
              (0.618, 0.53),
              (0.625, 0.52),
              (0.629, 0.44),
              (0.635, 0.42),
              (0.65, 0.66),
              (1., 0.71),
            ],
          ) + detail * 0.48
        }
        Iceland => {
          let column = (x * 64.).floor();
          0.13
            + 0.12 * (d - 2.)
            + 0.021 * column
            + 0.065 * noise(column as u32 + k as u32 * 91)
            + detail * 0.47
        }
        Lagoon if k == 0 => {
          profile(
            x,
            &[
              (0., 0.66),
              (0.22, 0.52),
              (0.38, 0.32),
              (0.41, 0.19),
              (0.46, 0.21),
              (0.51, 0.37),
              (0.58, 0.30),
              (0.64, 0.46),
              (0.8, 0.63),
              (1., 0.66),
            ],
          ) + detail * 0.48
        }
        Lagoon => 0.43 + d * 0.05 - 0.09 * (1. - edge) + detail * (0.78 - d * 0.14),
        Dolomites if k == 1 => {
          profile(
            x,
            &[
              (0., 0.45),
              (0.22, 0.37),
              (0.31, 0.46),
              (0.35, 0.18),
              (0.41, 0.15),
              (0.43, 0.35),
              (0.46, 0.11),
              (0.52, 0.09),
              (0.55, 0.33),
              (0.58, 0.21),
              (0.62, 0.21),
              (0.65, 0.39),
              (0.77, 0.51),
              (1., 0.3),
            ],
          ) + detail * 0.84
        }
        Dolomites => {
          h + 0.075
            - 0.095 * edge
            - if k >= 3 {
              0.05 * noise((x * 320.) as u32)
            } else {
              0.
            }
        }
        Milford if k == 0 => 0.46 - 0.23 * edge + detail,
        Milford if k == 1 => {
          profile(
            x,
            &[
              (0., 0.39),
              (0.19, 0.11),
              (0.27, 0.26),
              (0.37, 0.56),
              (0.51, 0.67),
              (0.63, 0.47),
              (0.78, 0.15),
              (0.93, 0.31),
              (1., 0.22),
            ],
          ) + detail * 0.91
        }
        Milford => 0.7 + 0.13 * (d - 2.) - 0.57 * edge.powi(2) + detail * 0.66,
        Highlands | Tuscany | Algonquin | Patagonia | Fjord | Glacier | Bamboo | Canyon => {
          unreachable!()
        }
        Alpine => h,
      }
    })
  }

  // Continuous profiles extend past both sides of the standard viewport.
  fn panorama(self, x: f64) -> [f64; 5] {
    std::array::from_fn(|k| {
      let d = k as f64;
      let u = x + 12.;
      let grain = texture(u * 53., d) - 0.5;
      let hill = (x * (7. + d) + d * 2.4).sin();
      match self {
        Fjord => {
          // Successive headlands alternate across the narrow channel.
          let side = if k % 2 == 0 { x } else { 1. - x };
          let inlet = smooth((side - 0.32 + 0.079 * d) / 0.37);
          0.17
            + 0.085 * d
            + 0.46 * inlet
            + 0.062 * hill
            + 0.034 * grain
            + 0.09 * (texture(u * 11., d) - 0.5)
        }
        Glacier if k < 3 => {
          0.32 + 0.096 * d + 0.084 * hill + 0.044 * grain + 0.12 * (texture(u * 14., d) - 0.5)
        }
        Glacier => {
          let block = (u * (7. + d) + d + 0.62 * texture(u * 6., d)).floor() as u32;
          let shelf = noise(block + 41 * k as u32);
          let facet = texture(u * 32., d) + texture(u * 13., d) - 0.5;
          0.7 - 0.17 * shelf + grain * 0.044 + 0.026 * facet * (2. * noise(block) - 1.)
        }
        Bamboo => 0.31 + 0.088 * d + 0.092 * hill + grain * 0.084,
        Canyon => {
          let mesa = texture(u * (6. + d), d * 7.) * 4.;
          let ledge = mesa.floor() + smooth((mesa.fract() - 0.35) / 0.3);
          0.43 + 0.148 * d - 0.061 * ledge + 0.043 * hill + grain * 0.013
        }
        Highlands => {
          let glen = (1. - ((x - 0.48) * 2.8).abs()).max(0.);
          0.28
            + 0.105 * d
            + 0.14 * glen
            + 0.085 * hill
            + 0.08 * (texture(u * 12., d) - 0.5)
            + grain * 0.023
        }
        Tuscany => {
          let field = 0.43 + d * 0.105 + 0.065 * hill + grain * 0.005;
          if k != 3 {
            return field;
          }
          // A line of tapered cypresses on the crest.
          let pos = (x - 0.27) / 0.034;
          let crown = (1. - (pos - pos.round()).abs() * 5.).max(0.).sqrt();
          if (-0.3..13.3).contains(&pos) {
            field - crown * (0.071 + 0.033 * noise((pos.round() as u32) + 51))
          } else {
            field
          }
        }
        Patagonia if k == 1 => {
          let peaks = profile(
            x.clamp(0., 1.),
            &[
              (0., 0.49),
              (0.25, 0.42),
              (0.33, 0.3),
              (0.36, 0.37),
              (0.41, 0.21),
              (0.43, 0.31),
              (0.47, 0.15),
              (0.49, 0.11),
              (0.51, 0.14),
              (0.54, 0.32),
              (0.56, 0.23),
              (0.58, 0.36),
              (0.62, 0.26),
              (0.65, 0.39),
              (0.8, 0.48),
              (1., 0.42),
            ],
          );
          peaks + grain * 0.041 + 0.018 * (texture(u * 250., d) - 0.5)
        }
        Patagonia => {
          0.41 + 0.085 * d + hill * 0.068 + grain * 0.052 + 0.08 * (texture(u * 13., d) - 0.5)
        }
        Algonquin => {
          let bank = 0.415 + 0.057 * d + 0.045 * hill + grain * 0.02;
          let tree = u * (192. - d * 36.);
          let center = 0.25 + 0.5 * noise(tree.floor() as u32 + 83 * k as u32);
          let tip = (1. - (tree.fract() - center).abs() * 3.8).max(0.);
          let pine = tip * (0.018 + d * 0.036) * noise(tree.floor() as u32 + 701 * k as u32);
          bank - pine
            + if k == 4 {
              0.14 * smooth(1. - (x - 0.53).abs() * 3.)
            } else {
              0.
            }
        }
        _ => unreachable!(),
      }
    })
  }

  pub(super) fn detail(
    self,
    c: Color,
    k: usize,
    x: f64,
    v: f64,
    gain: Color,
    gold: f64,
    bloom: f64,
    mist_offset: f64,
  ) -> Color {
    match self {
      Canyon => {
        let bedding = (v + 0.019 * (x * 5. + k as f64).sin()) * 46.;
        let band = noise(bedding as u32 + 59 * k as u32);
        let red = lit(
          [163. + 74. * band, 62. + 82. * band, 45. + 42. * band],
          gain,
        );
        mix(c, red, 0.16 + 0.105 * k as f64)
      }
      Fjord if k == 2 && (0.15..0.32).contains(&x) => {
        let dx = x + 0.009 * texture(53. * x, v * 13.) + 0.002 * texture(22., v * 47.);
        let stream = [0.181, 0.197, 0.209, 0.23, 0.243, 0.251, 0.278]
          .into_iter()
          .map(|center| (dx - center).abs())
          .fold(1., f64::min);
        let spray = smooth((v - 0.54) / 0.2);
        let veil = smooth(1. - stream / (0.002 + 0.004 * v + 0.009 * spray))
          * smooth((v - 0.31) / 0.15)
          * (0.38 + 0.53 * texture(x * 178., v * 29.));
        mix(c, lit([216., 240., 244.], gain), veil * (1. - 0.65 * spray))
      }
      Glacier if k >= 3 => {
        let crack = texture((x + 12. + 0.2 * v) * 115., v * 16.);
        mix(
          c,
          lit(
            [97. + 140. * crack, 195. + 51. * crack, 219. + 33. * crack],
            gain,
          ),
          0.9,
        )
      }
      Tuscany if k == 3 && v < 0.745 + 0.065 * (x * 10. + 7.2).sin() => lit([25., 52., 40.], gain),
      Tuscany if k >= 2 => {
        let furrow = (x * 270. + 90. * v * v + 10. * (x * 7.).sin()).sin();
        c.map(|a| a * (0.98 + 0.021 * furrow))
      }
      Highlands => {
        let haze =
          smooth(1. - (v - 0.56).abs() / 0.12) * texture((x + 12. + mist_offset) * 6., v * 31.);
        mix(c, lit([195., 206., 205.], gain), 0.32 * haze)
      }
      Patagonia if k == 1 => {
        let rock = texture((x + 12. + v * 0.08) * 134., v * 13.);
        mix(c, lit([249., 148., 104.], gain), gold * 0.65 * rock)
      }
      Fuji if k == 4 => {
        let buds = texture(x * 105., v * 60.) * 0.6 + texture(x * 340., v * 180.) * 0.4;
        mix(
          c,
          lit([255., 170. + buds * 59., 197. + buds * 42.], gain),
          bloom * (0.25 + 0.75 * smooth((buds - 0.12) * 1.85)) * smooth((0.73 - v) / 0.16),
        )
      }
      Iceland if k >= 2 => c.map(|a| a * (0.72 + 0.36 * (x * 64.).fract())),
      Dolomites if k == 1 => {
        let rock = 0.6 * texture(x * 78., v * 23.) + 0.4 * texture(x * 240., v * 11.);
        mix(
          c,
          lit([242., 169. - 44. * gold, 148.], gain),
          (0.16 + 0.34 * gold) * rock,
        )
      }
      Milford => {
        let c = if (v - 0.49).abs() < 0.16 {
          let mist =
            smooth(1. - (v - 0.49).abs() / 0.16) * texture((x + mist_offset) * 7., v * 30.);
          mix(c, lit([194., 221., 226.], gain), 0.42 * mist)
        } else {
          c
        };
        // Both falls, including the maximum bend and spray width.
        if v <= 0.28 || !((0.11..0.17).contains(&x) || (0.80..0.85).contains(&x)) {
          return c;
        }
        let x = x + 0.006 * texture(7., v * 11.) + 0.002 * texture(4., v * 47.);
        let dx = (x - 0.136)
          .abs()
          .min((x - 0.828).abs())
          .min((x - 0.148).abs() + 0.004);
        let width = 0.003 + 0.012 * v;
        let spray = smooth((width - dx) / width) * smooth((v - 0.28) / 0.12);
        mix(
          c,
          lit([203., 233., 235.], gain),
          spray * (0.5 + 0.46 * texture(x * 500., v * 22.)),
        )
      }
      _ => c,
    }
  }

  pub(super) fn water_tint(self, sky: Color, gain: Color, depth: f64) -> Color {
    let pigment = match self {
      Glacier => [54., 165., 190.],
      Lagoon | Seychelles => [47., 204., 180.],
      Fjord | Milford | Lofoten => [16., 81., 98.],
      Highlands | Algonquin => [38., 80., 77.],
      Iceland => [48., 76., 99.],
      _ => [29., 103., 129.],
    };
    mix(sky, lit(pigment, gain), 0.62 * depth)
  }

  pub(super) fn water(
    self,
    lake: Color,
    x: f64,
    y: f64,
    ripple: f64,
    gain: Color,
    band: Option<&Curtain>,
  ) -> Color {
    match self {
      Lagoon | Seychelles => {
        let reef = texture(x * 17., y * 42.) * 0.55 + texture(x * 52., y * 100.) * 0.45;
        let shallows = mix(
          [0., 107., 139.],
          [91., 242., 217.],
          smooth((y - 0.60) * 2.6 + 0.62 * (reef - 0.5)),
        );
        mix(
          lake,
          lit(shallows, gain),
          smooth((y - self.shore()) / 0.025) * if self == Lagoon { 0.55 } else { 0.38 },
        )
      }
      Iceland => {
        let coast = 0.74 + 0.22 * x + 0.018 * texture(x * 10., y * 4.) + ripple * 0.19;
        let wave = texture(x * 25., y * 160.);
        let surf = (coast - y) * 18. + 0.22 * texture(x * 13., y * 28.);
        let breaker =
          smooth(1. - surf.fract() / 0.2) * smooth((wave - 0.14) / 0.68) * smooth(surf * 4.);
        let foam = smooth(1. - (y - coast).abs() / 0.018).max(breaker * 0.76);
        let sand = lit([28., 32., 42.], gain);
        let sea = if y > coast {
          mix(lake, sand, 0.65 + 0.35 * smooth((y - coast) / 0.08))
        } else {
          lake
        };
        mix(sea, lit([225., 243., 249.], gain), foam * 0.88)
      }
      Fjord => mix(
        lake,
        lit([29., 132., 142.], gain),
        0.23 * smooth((y - 0.72) / 0.018),
      ),
      Glacier => {
        let sea = mix(
          lake,
          lit([25., 115., 157.], gain),
          0.24 * smooth((y - 0.64) / 0.018),
        );
        band.map_or(sea, |b| {
          mix(sea, b.light(sea, 0.55 - (y - 0.64) + ripple), 0.33)
        })
      }
      Lofoten => band.map_or(lake, |b| {
        mix(lake, b.light(lake, 0.53 - (y - 0.69) * 1.18 + ripple), 0.38)
      }),
      _ => lake,
    }
  }

  pub(super) fn aurora(self, alt: f64, direct: f64, lunar: f64, time: i64, w: i32) -> Vec<Curtain> {
    let strength = smooth((-alt - 4.) / 11.) * direct * (1. - 0.53 * lunar);
    if !matches!(self, Lofoten | Glacier) || strength == 0. {
      return vec![];
    }
    // Slow drift on the existing daylight schedule, with no animation timer.
    let phase = time as f64 / 86400000. * std::f64::consts::TAU;
    (0..w)
      .map(|col| {
        let x = col as f64 / w as f64;
        let fold = 0.09 * (x * 8. + phase).sin() + 0.035 * (x * 21. - phase).sin();
        let rays = 0.42 + 0.38 * texture(x * 72., 2.) + 0.2 * texture(x * 360., 4.);
        Curtain {
          base: 0.32 + fold,
          strength: strength * rays * smooth(4. * x) * smooth(4. * (1. - x)),
        }
      })
      .collect()
  }
}

pub(super) struct Curtain {
  base: f64,
  strength: f64,
}
impl Curtain {
  pub(super) fn light(&self, c: Color, y: f64) -> Color {
    let h = self.base - y;
    let glow = smooth((h + 0.035) / 0.055) * smooth(1. - h / 0.29);
    let hue = mix([63., 245., 167.], [137., 92., 236.], smooth(h / 0.22));
    mix(c, hue, glow * self.strength)
  }
}
