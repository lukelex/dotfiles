use super::{mix, noise, smooth, Color, Terrain, View};

pub(super) struct Storm {
  center: f64,
  scale: f64,
  seed: u32,
  strength: f64,
}

// Piecewise linear displacement gives the channel sharp bends. Anchor the
// lattice to the scene so a new observation never triggers a flash.
fn bend(y: f64, seed: u32) -> f64 {
  let sample = |frequency: f64, offset| {
    let p = (y + 4.) * frequency;
    let i = seed + offset + p as u32;
    let a = noise(i);
    a + (noise(i + 1) - a) * p.fract() - 0.5
  };
  0.034 * sample(21., 0u32) + 0.009 * sample(80., 1024) + 0.0025 * sample(280., 4096)
}

impl Storm {
  pub(super) fn new(
    icon: &str,
    terrain: Terrain,
    view: &View,
    width: i32,
    daylight: f64,
  ) -> Option<Self> {
    if icon != "cloud-lightning" {
      return None;
    }
    let seed = terrain as u32 * 16384;
    let x = match terrain {
      Terrain::Fuji => 0.78,
      Terrain::Seychelles => 0.42,
      _ => 0.32 + 0.36 * noise(seed + 8123),
    };
    let scale = width as f64 / view.span;
    Some(Self {
      center: (x - view.left) * scale,
      scale,
      seed,
      strength: 1. - 0.44 * daylight,
    })
  }

  pub(super) fn row(&self, y: f64, water: bool) -> impl Fn(Color, usize) -> Color {
    let center = self.center;
    let scale = self.scale;
    let path = |v| center + scale * (bend(v, self.seed) + (v - 0.15) * 0.09);
    let channel = path(y);
    let fork = |start, slope, seed| {
      let dx = bend(y, seed) - bend(start, seed);
      path(start) + scale * ((y - start) * slope + 0.48 * dx)
    };
    let left = fork(0.175, -0.46, 8231);
    let right = fork(0.245, 0.56, 9301);
    let fade = smooth((y - 0.075) / 0.085) * smooth((0.61 - y) / 0.18);
    let core = self.strength * fade * if water { 0. } else { 0.86 };
    let halo =
      self.strength * smooth(1. - (y - 0.17).abs() / 0.33) * if water { 0.12 } else { 0.34 };
    // Cover the distance to the neighboring scanlines on steep bends.
    let step = 16. / (9. * scale);
    let slope = (path(y + step) - path(y - step)) * 0.5;
    let radius = (scale * 0.00068).max(1.15) * slope.hypot(1.);
    let glow = (path(y - 0.006) + channel + path(y + 0.006)) / 3.;
    move |c, col| {
      let x = col as f64;
      let dx = (x - center).abs();
      if dx > scale * 0.22 {
        return c;
      }
      let cloud = halo * smooth(1. - dx / (scale * 0.22));
      let c = mix(c, [156., 163., 231.], cloud);
      if core == 0. || dx > scale * 0.12 {
        return c;
      }
      let d = (x - channel).abs();
      let mut light =
        0.16 * smooth(1. - (x - glow).abs() / (scale * 0.015)) + 0.84 * smooth(1. - d / radius);
      if (0.175..0.31).contains(&y) {
        light += 0.5 * smooth((0.31 - y) / 0.135) * smooth(1. - (x - left).abs() / radius);
      }
      if (0.245..0.35).contains(&y) {
        light += 0.42 * smooth((0.35 - y) / 0.105) * smooth(1. - (x - right).abs() / radius);
      }
      mix(c, [240., 239., 255.], core * light.min(1.))
    }
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn only_thunderstorms_light_the_sky_and_water_gets_only_the_glow() {
    let view = View::new(1920, 1080, Terrain::Fuji);
    for icon in ["", "cloud", "cloud-rain", "cloud-drizzle"] {
      assert!(Storm::new(icon, Terrain::Fuji, &view, 1920, 0.).is_none());
    }
    let storm = Storm::new("cloud-lightning", Terrain::Fuji, &view, 1920, 0.).unwrap();
    let sky = storm.row(0.22, false);
    let water = storm.row(0.22, true);
    assert_eq!(sky([0.; 3], 0), [0.; 3]);
    assert!((0..1920).any(|i| sky([0.; 3], i)[2] > 150.));
    assert!((0..1920).all(|i| water([0.; 3], i)[2] < 30.));
  }
}
