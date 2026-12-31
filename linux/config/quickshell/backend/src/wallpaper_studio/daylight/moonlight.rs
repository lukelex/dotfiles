use super::{mix, smooth, texture, Color};

// A bright Earth lights the dark limb of a crescent. Avoid a ghost disc
// at conjunction, and let twilight wash the faint light away.
pub(super) fn earthshine(fraction: f64, night: f64, direct: f64) -> f64 {
  0.14 * smooth(fraction / 0.045) * smooth((0.52 - fraction) / 0.4)
    * night * night * direct
}

// Disc-local coordinates keep the basalt plains and crater rims attached
// to the moon as the terminator moves. Sample only inside the lunar limb.
pub(super) fn surface(dx: f64, dy: f64, (sin, cos): (f64, f64)) -> f64 {
  let x = dx * cos - dy * sin;
  let y = dx * sin + dy * cos;
  let fine = texture(24. + x * 19., 24. + y * 19.) - 0.5;
  let rough = texture(9. + x * 7., 9. + y * 7.) - 0.5;
  let plain = |u: f64, v: f64, a: f64, b: f64| {
    let r = ((x - u) / a).powi(2) + ((y - v) / b).powi(2);
    smooth(1.4 - r + 1.3 * rough + 0.45 * fine)
  };
  let maria = plain(-0.49, -0.17, 0.32, 0.49)
    .max(plain(-0.19, -0.41, 0.3, 0.27))
    .max(plain(0.29, -0.22, 0.27, 0.32))
    .max(plain(0.58, 0.02, 0.22, 0.21))
    .max(plain(-0.24, 0.34, 0.21, 0.14));
  let crater = |u: f64, v: f64, radius: f64| {
    let r = ((x - u).powi(2) + (y - v).powi(2)) / (radius * radius);
    smooth(1. - (r - 1.).abs()) - 0.7 * smooth(1. - r)
  };
  let rims = crater(-0.14, 0.68, 0.061) + crater(-0.34, -0.1, 0.054);
  1.02 - 0.15 * maria + 0.038 * fine + 0.04 * rough + 0.075 * rims
}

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
  fn earthshine_peaks_on_a_crescent_in_a_dark_sky() {
    let crescent = earthshine(0.12, 1., 1.);
    assert!(crescent > 0. && crescent < 0.2);
    assert!(earthshine(0.12, 0.4, 1.) < crescent);
    assert_eq!(earthshine(0., 1., 1.), 0.);
    assert_eq!(earthshine(0.12, 1., 0.), 0.);
    assert_eq!(earthshine(0.6, 1., 1.), 0.);
  }

  #[test]
  fn maria_rotate_with_the_disc_and_stay_darker_than_highlands() {
    let plain = surface(-0.49, -0.17, (0., 1.));
    assert_eq!(plain, surface(-0.17, 0.49, (1., 0.)));
    assert!(plain < surface(0.32, 0.6, (0., 1.)));
  }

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
