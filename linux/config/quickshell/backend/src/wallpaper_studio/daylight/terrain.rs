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
pub(super) fn profile(x: f64, points: &[(f64, f64)]) -> f64 {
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
      Dolomites => 1.,
      Alpine => 0.69,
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
      Lofoten => 0.32,
      Fuji => 0.35,
      Dolomites => 0.13,
      Alpine => 0.31,
      Patagonia => 0.21,
      Fjord => 0.25,
      Glacier => 0.39,
      _ => 0.,
    }
  }

  pub(super) fn ridges(self, x: f64) -> [f64; 5] {
    match self {
      Fuji => return super::fuji::ridges(x),
      Tuscany => return super::tuscany::ridges(x),
      Canyon => return super::canyon::ridges(x),
      _ => {}
    }
    // Continue the silhouettes beyond the original canvas. Match the
    // elevation at each edge, then introduce new ridges, never mirrored tiles.
    if matches!(
      self,
      Highlands | Algonquin | Patagonia | Fjord | Glacier | Bamboo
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
      let detail = h - (0.39 + 0.082 * k as f64 - 0.21 * edge) - 0.145;
      let d = k as f64;
      match self {
        Seychelles => 0.515 + 0.033 * d + 0.32 * (x - 0.47).abs() + 0.29 * detail,
        Dunes => 0.53 + 0.03 * d - 0.08 * edge + detail * 0.17,
        Iguazu => 0.355 + 0.034 * d - 0.025 * edge + detail * 0.24,
        Pillars => h + 0.04,
        Lofoten => match k {
          0 => 0.445 - 0.21 * edge + detail,
          1 => {
            profile(
              x,
              &[
                (0., 0.19),
                (0.09, 0.24),
                (0.15, 0.21),
                (0.26, 0.48),
                (0.35, 0.55),
                (0.44, 0.37),
                (0.51, 0.29),
                (0.542, 0.204),
                (0.568, 0.213),
                (0.596, 0.116),
                (0.617, 0.124),
                (0.648, 0.207),
                (0.66, 0.28),
                (0.702, 0.29),
                (0.75, 0.393),
                (0.78, 0.362),
                (0.87, 0.46),
                (0.94, 0.29),
                (1., 0.32),
              ],
            ) + detail * 0.92
          }
          2 => {
            0.74 - 0.64 * smooth((0.39 - x) / 0.45) - 0.29 * smooth((x - 0.53) / 0.44)
              + detail * 0.7
          }
          3 => {
            0.77 - 0.37 * smooth((0.3 - x) / 0.4) - 0.22 * smooth((x - 0.43) / 0.49) + detail * 0.53
          }
          _ => {
            0.73 - 0.092 * smooth((x - 0.45) / 0.38) - 0.1 * smooth((0.28 - x) / 0.4)
              + detail * 0.29
          }
        },
        Iceland if k == 0 => 0.68 - 0.32 * x.powi(5) + detail * 0.3,
        Iceland if k == 1 => {
          profile(
            x,
            &[
              (0., 0.71),
              (0.382, 0.64),
              (0.411, 0.554),
              (0.428, 0.549),
              (0.449, 0.365),
              (0.46, 0.405),
              (0.469, 0.368),
              (0.483, 0.501),
              (0.494, 0.488),
              (0.518, 0.308),
              (0.526, 0.314),
              (0.54, 0.488),
              (0.582, 0.594),
              (0.619, 0.642),
              (0.676, 0.653),
              (0.712, 0.562),
              (0.725, 0.434),
              (0.736, 0.453),
              (0.748, 0.57),
              (0.761, 0.58),
              (0.77, 0.66),
              (1., 0.71),
            ],
          ) + detail * 0.48
        }
        Iceland => {
          let column = (x * 64. + 0.35 * texture(71. * x, d)).floor();
          0.13
            + 0.12 * (d - 2.)
            + 0.024 * column
            + 0.083 * noise(column as u32 + k as u32 * 91)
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
        Lagoon => {
          0.65 + d * 0.041 - (0.345 - d * 0.032) * smooth(1. - (x - 0.43 - d * 0.033).abs() / 0.49)
            + detail * (0.78 - d * 0.14)
        }
        Dolomites if k == 1 => {
          profile(
            x,
            &[
              (0., 0.45),
              (0.22, 0.37),
              (0.273, 0.472),
              (0.296, 0.268),
              (0.33, 0.221),
              (0.35, 0.143),
              (0.376, 0.127),
              (0.389, 0.216),
              (0.404, 0.16),
              (0.428, 0.394),
              (0.441, 0.255),
              (0.479, 0.192),
              (0.525, 0.099),
              (0.556, 0.11),
              (0.571, 0.218),
              (0.583, 0.17),
              (0.596, 0.405),
              (0.635, 0.264),
              (0.663, 0.216),
              (0.703, 0.288),
              (0.722, 0.423),
              (0.77, 0.51),
              (1., 0.3),
            ],
          ) + detail * 0.84
        }
        Dolomites if k == 0 => 0.54 - 0.264 * edge + detail,
        Dolomites if k == 2 => 0.643 - 0.111 * edge + detail * 0.45 + 0.043 * (x * 27.).sin(),
        Dolomites if k == 3 => 0.765 - 0.186 * x + detail * 0.42 - texture(x * 480., 2.) * 0.024,
        Dolomites => 0.70 + 0.17 * x + 0.036 * (x * 10.).sin() + detail * 0.15,
        Milford if k == 0 => 0.49 - 0.23 * edge + detail,
        Milford if k == 1 => {
          profile(
            x,
            &[
              (0., 0.39),
              (0.22, 0.32),
              (0.39, 0.645),
              (0.45, 0.478),
              (0.49, 0.45),
              (0.556, 0.246),
              (0.59, 0.181),
              (0.64, 0.384),
              (0.66, 0.416),
              (0.724, 0.681),
              (0.81, 0.39),
              (0.93, 0.31),
              (1., 0.22),
            ],
          ) + detail * 0.91
        }
        Milford => {
          0.78 + 0.081 * (d - 2.)
            - 0.61 * smooth((0.465 - x) / 0.36)
            - 0.7 * smooth((x - 0.69) / 0.334)
            + detail * 0.66
        }
        Fuji | Highlands | Tuscany | Algonquin | Patagonia | Fjord | Glacier | Bamboo | Canyon => {
          unreachable!()
        }
        Alpine if k == 0 => 0.34 - 0.16 * smooth(1. - (x - 0.51).abs() / 0.28) + detail,
        Alpine if k == 1 => {
          0.61 - 0.455 * smooth((0.6 - x) / 0.48) - 0.46 * smooth((x - 0.52) / 0.32) + detail
        }
        Alpine => {
          0.752 + 0.048 * (d - 2.) - (0.78 - 0.13 * d) * edge + detail * 0.57
            - 0.023 * texture(x * 512., d)
        }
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
          0.28 + 0.145 * d + 0.065 * hill + 0.044 * grain + 0.12 * (texture(u * 14., d) - 0.5)
        }
        Glacier => {
          // Broken tabular ice beyond a wind-sculpted foreground shelf.
          let block = u * if k == 3 { 9. } else { 3.1 } + 0.18 * texture(u * 5., d);
          let height = noise(block as u32 + 43 * k as u32);
          let face = block.fract();
          let shelf = smooth(face * 11.) * smooth((0.78 - face) * 4.);
          let crest = if k == 3 {
            0.064 + 0.045 * height
          } else {
            0.056 + height * (0.145 - 0.11 * face) + 0.053 * smooth((face - 0.36) * 21.)
          };
          0.688 - crest * shelf + 0.039 * grain + 0.016 * (texture(u * 219., d) - 0.5)
        }
        Bamboo => 0.31 + 0.088 * d + 0.092 * hill + grain * 0.084,
        Highlands => match k {
          0 => 0.35 - 0.15 * smooth(1. - (x - 0.699).abs() / 0.26) + grain * 0.031 + hill * 0.05,
          4 => 0.799 - 0.088 * smooth(1. - (x - 0.312).abs() / 0.24) + grain * 0.019,
          _ => 0.36 + 0.095 * d + 0.088 * hill + 0.06 * (texture(u * 9., d) - 0.5) + grain * 0.02,
        },
        Patagonia if k == 1 => {
          let peaks = profile(
            x.clamp(0., 1.),
            &[
              (0., 0.49),
              (0.25, 0.42),
              (0.316, 0.366),
              (0.349, 0.26),
              (0.367, 0.25),
              (0.404, 0.382),
              (0.431, 0.417),
              (0.447, 0.215),
              (0.469, 0.127),
              (0.477, 0.09),
              (0.493, 0.11),
              (0.518, 0.284),
              (0.54, 0.174),
              (0.569, 0.153),
              (0.591, 0.284),
              (0.609, 0.18),
              (0.649, 0.208),
              (0.679, 0.4),
              (0.8, 0.48),
              (1., 0.42),
            ],
          );
          peaks + grain * 0.041 + 0.018 * (texture(u * 250., d) - 0.5)
        }
        Patagonia => {
          0.334
            + 0.114 * d
            + hill * 0.052
            + grain * 0.036
            + 0.077 * (texture(u * 13., d) - 0.5)
            + if k >= 3 {
              0.11 * smooth(1. - (x - 0.52).abs() * 2.6)
            } else {
              0.
            }
        }
        Algonquin => {
          let bank = 0.445 + 0.063 * d + 0.035 * hill + grain * 0.028;
          let tree = u * (330. - d * 58.);
          let center = 0.25 + 0.5 * noise(tree.floor() as u32 + 83 * k as u32);
          let tip = (1. - (tree.fract() - center).abs() * 2.9).max(0.);
          let pine = tip * (0.016 + d * 0.014) * noise(tree.floor() as u32 + 701 * k as u32);
          bank - pine
            + if k == 4 {
              0.108 - 0.158 * smooth((x - 0.673) / 0.22) - 0.135 * smooth((0.32 - x) / 0.22)
            } else {
              0.
            }
        }
        _ => unreachable!(),
      }
    })
  }

  pub(super) fn mist(
    self,
    c: Color,
    k: usize,
    x: f64,
    v: f64,
    gain: Color,
    mist_offset: f64,
  ) -> Color {
    match self {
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
      Highlands if (v - 0.56).abs() < 0.12 => {
        let haze =
          smooth(1. - (v - 0.56).abs() / 0.12) * texture((x + 12. + mist_offset) * 6., v * 31.);
        mix(c, lit([195., 206., 205.], gain), 0.32 * haze)
      }
      Milford => {
        let c = if (v - 0.49).abs() < 0.16 {
          let mist =
            smooth(1. - (v - 0.49).abs() / 0.16) * texture((x + 12. + mist_offset) * 7., v * 30.);
          mix(c, lit([194., 221., 226.], gain), 0.42 * mist)
        } else {
          c
        };
        // Both falls, including the maximum bend and spray width.
        if v <= 0.28 || !(0.11..0.17).contains(&x) {
          return c;
        }
        let x = x + 0.006 * texture(7., v * 11.) + 0.002 * texture(4., v * 47.);
        let dx = (x - 0.136).abs().min((x - 0.148).abs() + 0.004);
        let width = 0.001 + 0.006 * v;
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
      Alpine => [32., 171., 169.],
      Patagonia => [48., 143., 162.],
      Highlands | Algonquin => [38., 80., 77.],
      Iceland => [48., 76., 99.],
      _ => [29., 103., 129.],
    };
    mix(sky, lit(pigment, gain), 0.62 * depth)
  }

  pub(super) fn water_line(
    self,
    y: f64,
    ripple: f64,
    gain: Color,
  ) -> impl FnMut(Color, f64, Option<&Curtain>) -> Color {
    // Reuse lattice corners across the scanline, including displaced reflections.
    let mut reef_large = super::texture_line(y * 32.);
    let mut reef_small = super::texture_line(y * 110.);
    let reef_opacity = smooth((y - self.shore()) / 0.045) * if self == Lagoon { 0.71 } else { 0.52 };
    move |lake, x, band| match self {
      Lagoon | Seychelles => {
        let reef = reef_large((x + 12.) * 7.) * 0.66 + reef_small((x + 12.) * 32.) * 0.34;
        let shallows = mix(
          [0., 107., 139.],
          [91., 242., 217.],
          smooth((y - 0.63) * 3.9 + 1.08 * (reef - 0.5)),
        );
        mix(lake, lit(shallows, gain), reef_opacity)
      }
      Iceland => {
        let x = x + 12.;
        let coast = 0.736 + 0.216 * (x - 12.) + 0.034 * texture(x * 6., y * 4.) + ripple * 0.31;
        let wave = texture(x * 33., y * 143.);
        let surf = (coast - y) * 14. + 0.35 * texture(x * 13., y * 28.);
        let breaker =
          smooth(1. - surf.fract() / 0.2) * smooth((wave - 0.14) / 0.68) * smooth(surf * 4.);
        let foam = smooth(1. - (y - coast).abs() / (0.007 + 0.042 * wave)).max(breaker * 0.76);
        let sand = lit([28., 32., 42.], gain);
        let sea = if y > coast {
          mix(lake, sand, 0.65 + 0.35 * smooth((y - coast) / 0.08))
        } else {
          lake
        };
        mix(
          sea,
          lit([225., 243., 249.], gain),
          foam * (0.52 + 0.48 * wave),
        )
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
    if !matches!(self, Lofoten | Glacier) || alt >= -6. || direct <= 0.25 {
      return vec![];
    }
    let strength = aurora_strength(alt, direct, lunar, time);
    if strength == 0. {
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

// Illustrative activity, not a geomagnetic forecast. Blend daily samples
// continuously so midnight, restarts and different displays agree.
fn aurora_strength(alt: f64, direct: f64, lunar: f64, time: i64) -> f64 {
  let day = time.div_euclid(86_400_000) as u32;
  let t = smooth(time.rem_euclid(86_400_000) as f64 / 86_400_000.);
  let activity = noise(day) * (1. - t) + noise(day.wrapping_add(1)) * t;
  let darkness = smooth((-alt - 6.) / 10.);
  let transmission = direct * smooth((direct - 0.25) / 0.55);
  darkness * transmission * smooth((activity - 0.25) / 0.65) * (1. - 0.72 * lunar)
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn aurora_has_quiet_nights_and_fades_under_moon_clouds_and_twilight() {
    let midnight = 20628 * 86_400_000_i64;
    let clear = aurora_strength(-20., 1., 0., midnight);
    assert!(clear > 0.9);
    for (alt, direct, lunar) in [(-10., 1., 0.), (-20., 0.62, 0.), (-20., 1., 1.)] {
      let dim = aurora_strength(alt, direct, lunar, midnight);
      assert!(dim > 0. && dim < clear * 0.5);
    }
    assert_eq!(aurora_strength(-20., 1., 0., midnight + 86_400_000), 0.);
    assert_eq!(aurora_strength(-20., 0.12, 0., midnight), 0.);
    assert_eq!(aurora_strength(-6., 1., 0., midnight), 0.);
    assert!((aurora_strength(-20., 1., 0., midnight - 1) - clear).abs() < 1e-8);
  }
}

pub(super) struct Curtain {
  base: f64,
  strength: f64,
}
impl Curtain {
  pub(super) fn light(&self, c: Color, y: f64) -> Color {
    let h = self.base - y;
    if h <= -0.035 || h >= 0.29 {
      return c;
    }
    let glow = smooth((h + 0.035) / 0.055) * smooth(1. - h / 0.29);
    let hue = mix([63., 245., 167.], [137., 92., 236.], smooth(h / 0.22));
    mix(c, hue, glow * self.strength)
  }
}
