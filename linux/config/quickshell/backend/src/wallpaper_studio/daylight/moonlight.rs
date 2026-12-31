use super::{mix, smooth, Color};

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
  fn only_translucent_nearby_clouds_catch_light() {
    let c = [30.; 3];
    assert_eq!(cloud_edge(c, 0., 1., 1.), c);
    assert_eq!(cloud_edge(c, 1., 1., 1.), c);
    assert_eq!(cloud_edge(c, 0.5, 36., 1.), c);
    assert_eq!(cloud_edge(c, 0.5, 2., 0.), c);
    assert!(cloud_edge(c, 0.5, 2., 1.)[0] > 30.);
  }
}
