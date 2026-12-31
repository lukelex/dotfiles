use super::{mix, smooth, Color};

// Only evaluated for actual stars. The unlit lunar limb also blocks starlight.
pub(super) fn star(dx: f64, dy: f64, visible: f64, lunar: f64) -> f64 {
  let d = dx * dx + dy * dy;
  let occultation = 1. - visible * smooth((1.05 - d) * 10.);
  occultation * (0.9 - 0.38 * lunar) * (1. - lunar * smooth(1. - d / 130.))
}

// Broken cloud is a proxy for a thin scattering layer. Suppress the ring
// when the sky is clear or the moon is veiled by dense cloud.
pub(super) fn halo(cover: f64) -> f64 {
  0.16 * smooth(cover / 0.35) * smooth((0.78 - cover) / 0.4)
}

pub(super) fn glow(d: f64, halo: f64) -> f64 {
  let core = 0.34 / (1. + 0.32 * d) + 0.12 / (1. + 0.046 * d);
  if halo == 0. || !(21. ..54.).contains(&d) {
    return core;
  }
  // Squared disc radii: a defined inside edge and a softer outer falloff.
  core + halo * smooth((d - 21.) / 7.) * smooth((54. - d) / 26.)
}

// Thin edges scatter light. The opaque centre of a cloud still hides the moon.
pub(super) fn cloud_edge(color: Color, opacity: f64, distance_sq: f64, strength: f64) -> Color {
  if strength == 0. || distance_sq >= 36. || opacity == 0. || opacity == 1. {
    return color;
  }
  let scatter = 4. * opacity * (1. - opacity) * smooth(1. - distance_sq / 36.);
  mix(color, [191., 215., 247.], 0.42 * strength * scatter)
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn stars_recover_with_distance_and_disappear_behind_a_crescent() {
    assert_eq!(star(0., 0., 1., 0.04), 0.);
    assert_eq!(star(0., 0., 0., 0.), 0.9);
    assert!(star(2., 0., 1., 1.) < star(8., 0., 1., 1.));
    assert_eq!(star(13., 0., 1., 1.), 0.52);
  }

  #[test]
  fn thin_cloud_has_a_halo_away_from_the_disc() {
    assert_eq!(halo(0.), 0.);
    assert_eq!(halo(0.88), 0.);
    let ring = halo(0.38);
    assert!(glow(28., ring) > glow(28., 0.));
    assert_eq!(glow(0., ring), glow(0., 0.));
    assert_eq!(glow(54., ring), glow(54., 0.));
  }

  #[test]
  fn only_translucent_nearby_clouds_catch_light() {
    let c = [30.; 3];
    assert_eq!(cloud_edge(c, 0., 1., 1.), c);
    assert_eq!(cloud_edge(c, 1., 1., 1.), c);
    assert_eq!(cloud_edge(c, 0.5, 36., 1.), c);
    assert_eq!(cloud_edge(c, 0.5, 2., 0.), c);
    assert!(cloud_edge(c, 0.5, 2., 1.)[0] > 30.);
  }
}
