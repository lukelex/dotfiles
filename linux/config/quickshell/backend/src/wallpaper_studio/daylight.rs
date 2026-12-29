use super::*;
use chrono::{DateTime, Datelike, Timelike};
use gdk_pixbuf::{prelude::PixbufLoaderExt, PixbufLoader};

pub(super) const SCENES: [&str; 5] = [
  "",
  "scene:anse",
  "scene:sossusvlei",
  "scene:iguazu",
  "scene:zhangjiajie",
];

pub(super) fn today() -> io::Result<String> {
  let now = gio::glib::DateTime::now_local().map_err(io::Error::other)?;
  Ok(format!(
    "{:04}-{:02}-{:02}",
    now.year(),
    now.month(),
    now.day_of_month()
  ))
}

// Persist the last local date alongside the rule under the collection lock.
// A missed midnight advances once, even after several days away.
pub(super) fn advance(state: &mut Library, date: String) {
  if state.mode != "daylight" || !state.midnight_rotation || date <= state.daylight_date {
    return;
  }
  let current = state.rules.get("daylight").map_or("", String::as_str);
  let next = SCENES
    .iter()
    .position(|id| *id == current)
    .map_or(0, |i| (i + 1) % SCENES.len());
  if next == 0 {
    state.rules.remove("daylight");
  } else {
    state.rules.insert("daylight".into(), SCENES[next].into());
  }
  state.daylight_date = date;
}
use gdk_pixbuf::{Colorspace, Pixbuf};

pub(super) fn art(source: &str) -> Option<&'static [u8]> {
  match source {
    "scene:anse" => Some(include_bytes!("anse.svg")),
    "scene:sossusvlei" => Some(include_bytes!("sossusvlei.svg")),
    "scene:iguazu" => Some(include_bytes!("iguazu.svg")),
    "scene:zhangjiajie" => Some(include_bytes!("zhangjiajie.svg")),
    _ => None,
  }
}

fn landscape(svg: &[u8], w: i32, h: i32) -> io::Result<Pixbuf> {
  let loader = PixbufLoader::with_type("svg").map_err(io::Error::other)?;
  loader.set_size(w, h);
  loader.write(svg).map_err(io::Error::other)?;
  loader.close().map_err(io::Error::other)?;
  loader
    .pixbuf()
    .filter(|p| p.width() == w && p.height() == h && p.n_channels() == 4)
    .ok_or_else(|| invalid("Invalid landscape layer"))
}

#[derive(Deserialize)]
struct Request {
  time: i64,
  latitude: f64,
  longitude: f64,
  source: String,
  preview: bool,
  #[serde(default)]
  scheduled: bool,
}

// NOAA fractional-year approximation. UTC plus east-positive longitude
// avoids local time offsets and discontinuities at daylight saving changes.
fn solar(r: &Request, time: i64) -> io::Result<(f64, f64)> {
  let t = DateTime::from_timestamp_millis(time).ok_or_else(|| invalid("Invalid date"))?;
  if r.latitude.abs() > 90. || r.longitude.abs() > 180. {
    return Err(invalid("Check your display location."));
  }
  let minutes = t.num_seconds_from_midnight() as f64 / 60.;
  let g = std::f64::consts::TAU / 365. * (t.ordinal0() as f64 + minutes / 1440. - 0.5);
  let correction = 229.18
    * (0.000075 + 0.001868 * g.cos()
      - 0.032077 * g.sin()
      - 0.014615 * (2. * g).cos()
      - 0.040849 * (2. * g).sin());
  let dec = 0.006918 - 0.399912 * g.cos() + 0.070257 * g.sin() - 0.006758 * (2. * g).cos()
    + 0.000907 * (2. * g).sin()
    - 0.002697 * (3. * g).cos()
    + 0.00148 * (3. * g).sin();
  let angle = ((minutes + correction) / 4. + r.longitude - 180.).to_radians();
  let lat = r.latitude.to_radians();
  let elevation = (lat.sin() * dec.sin() + lat.cos() * dec.cos() * angle.cos())
    .clamp(-1., 1.)
    .asin()
    .to_degrees();
  Ok((elevation, angle))
}

// Look ahead so a long nighttime interval ends as soon as twilight begins.
fn next_frame(r: &Request, alt: f64) -> io::Result<i64> {
  let interval = |angle: f64| match angle {
    a if a < -10. => 15,
    a if a <= 10. => 1,
    a if a < 21. => 3,
    _ => 10,
  };
  let minutes = interval(alt);
  for minute in 1..minutes {
    let time = r.time + minute * 60_000;
    if interval(solar(r, time)?.0) < minutes {
      return Ok(time);
    }
  }
  Ok(r.time + minutes * 60_000)
}

fn smooth(x: f64) -> f64 {
  let t = x.clamp(0., 1.);
  t * t * (3. - 2. * t)
}

type Color = [f64; 3];
fn mix(a: Color, b: Color, t: f64) -> Color {
  std::array::from_fn(|i| a[i] + (b[i] - a[i]) * t)
}

fn noise(i: u32) -> f64 {
  let a = i.wrapping_mul(0x9e3779b9);
  let b = (a ^ (a >> 16)).wrapping_mul(0x85ebca6b);
  (b ^ (b >> 13)) as f64 / u32::MAX as f64
}

fn ridge(x: f64, layer: u32) -> f64 {
  let mut y = 0.39 + 0.082 * layer as f64 - 0.21 * (2. * x - 1.).abs();
  for octave in 0..9 {
    let p = x * (5 << octave) as f64;
    let i = p as u32 + layer * 10000;
    y += (noise(i) + (noise(i + 1) - noise(i)) * p.fract()) * 0.14 * 0.55_f64.powi(octave);
  }
  y
}

pub(super) fn render(request: &str) -> io::Result<()> {
  let r: Request = serde_json::from_str(request)?;
  let (alt, hour) = solar(&r, r.time)?;
  let daylight = smooth((alt + 10.) / 26.);
  let gold = smooth((alt + 10.) / 10.) * smooth((21. - alt) / 21.);
  let top = mix([8., 13., 38.], [56., 143., 206.], daylight);
  let horizon = mix(
    mix([57., 71., 111.], [225., 245., 244.], daylight),
    [255., if hour.sin() < 0. { 192. } else { 145. }, 97.],
    gold,
  );
  let (w, h) = if r.preview { (640, 360) } else { (3200, 1800) };
  let pillars = r.source == "scene:zhangjiajie";
  let sun_x = 0.5 + 0.31 * hour.sin();
  let sun_y = 0.57 - 0.46 * (alt / 55.).tanh();
  let mut photo = None;
  let layer = art(&r.source).map(|svg| landscape(svg, w, h)).transpose()?;
  let rgba = layer.as_ref().map(|p| p.read_pixel_bytes());
  if layer.is_none() && !r.source.is_empty() {
    let path = image(&r.source)?;
    let (width, height) =
      image_size(&path).ok_or_else(|| invalid("Cannot read daylight image."))?;
    size(width as u32, height as u32)?;
    let pix = Pixbuf::from_file_at_scale(path, w, h, true).map_err(io::Error::other)?;
    photo = Some(pix.apply_embedded_orientation().unwrap_or(pix));
  }
  let (w, h) = photo.as_ref().map_or((w, h), |p| (p.width(), p.height()));
  let pixels = photo.as_ref().map(|p| p.read_pixel_bytes());
  let mut data = vec![0; (w * h * 3) as usize];
  let ridges: Vec<[f64; 5]> = (0..w)
    .map(|x| std::array::from_fn(|k| ridge(x as f64 / w as f64, k as u32)))
    .collect();
  let gain = mix([0.32, 0.41, 0.61], [1.03, 1.02, 1.], daylight);
  let gain = mix(gain, [1.04, 0.81, 0.66], gold);
  for (i, out) in data.chunks_exact_mut(3).enumerate() {
    let col = i % w as usize;
    let row = i / w as usize;
    let x = col as f64 / w as f64;
    let y = row as f64 / h as f64;
    let mut color = if let (Some(p), Some(bytes)) = (&photo, &pixels) {
      let offset = row * p.rowstride() as usize + col * p.n_channels() as usize;
      std::array::from_fn(|k| bytes[offset + k] as f64 * gain[k])
    } else {
      let water = layer.is_none() && y > 0.79;
      let ripple = (noise(row as u32) - 0.5) * (y - 0.79) * 0.25;
      let v = if water { 1.58 - y + ripple } else { y };
      let mut c = mix(top, horizon, smooth(v / 0.63));
      if noise((x * 1600.) as u32 + 1600 * (v * 900.) as u32) > 0.99945 {
        c = mix(c, [255.; 3], 0.78 * (1. - daylight));
      }
      // Stylized full moon opposite the sun, on a shallower arc.
      for sign in [1., -1.] {
        let dx = (x - 0.5 - 0.31 * sign * hour.sin()) * 16. / 9.;
        let dy = v - 0.57 + 0.46 * (alt * sign / 55.).tanh();
        let d = dx * dx + dy * dy;
        let light = if sign > 0. {
          [255., 246., 206.]
        } else {
          [203., 226., 255.]
        };
        c = mix(
          c,
          light,
          smooth((alt * sign + 5.) / 12.)
            * (0.55 / (1. + 180. * d) + 0.45 * smooth((0.0018 - d) / 0.0002)),
        );
      }
      if let (Some(p), Some(bytes)) = (&layer, &rgba) {
        let offset = row * p.rowstride() as usize + col * 4;
        let foreground = std::array::from_fn(|k| bytes[offset + k] as f64 * gain[k]);
        c = mix(c, foreground, bytes[offset + 3] as f64 / 255.);
        // Integrate sky visibility towards the moving sun through the mist.
        // Opaque foreground cliffs occlude both the glow and the shafts.
        if pillars && alt > 0. && y > sun_y && bytes[offset + 3] < 255 {
          let mut light = 1.;
          let mut sum = 0.;
          for step in 1..=32 {
            let t = step as f64 / 32.;
            let sx = ((x + (sun_x - x) * t) * w as f64) as usize;
            let sy = ((y + (sun_y - y) * t) * h as f64) as usize;
            let alpha = bytes[sy * p.rowstride() as usize + sx * 4 + 3] as f64 / 255.;
            light *= 1. - smooth((alpha - 0.62) / 0.38);
            sum += light;
          }
          let distance = ((x - sun_x) * 1.78).hypot(y - sun_y);
          let angle = ((x - sun_x) * 1.78).atan2(y - sun_y);
          let shafts = 0.55 + 0.3 * (17. * angle).cos() + 0.15 * (39. * angle).sin();
          let beam = smooth(alt / 9.)
            * shafts
            * smooth((y - sun_y) / 0.15)
            * (1. - smooth(distance / 1.15))
            * (1. - smooth(bytes[offset + 3] as f64 / 255.));
          c = mix(c, [255., 235. - gold * 39., 174.], beam * sum / 37.);
        }
      } else {
        for (k, height) in ridges[col].iter().enumerate() {
          if v >= *height {
            let depth = k as f64 / 4.;
            c = mix(
              mix([8., 16., 34.], [12., 68., 76.], daylight),
              horizon,
              (0.64 - 0.14 * k as f64 + (v - height) * 0.48) * (1. - depth * 0.3),
            );
          }
        }
      }
      if water {
        mix(c, top, 0.28 + ripple * 4.)
      } else {
        c
      }
    };
    let grain = (noise(i as u32) - 0.5) * 2.;
    for (dst, channel) in out.iter_mut().zip(color.iter_mut()) {
      *dst = (*channel + grain) as u8;
    }
  }
  let dir = xdg("XDG_CACHE_HOME", ".cache")?.join("qs-daylight");
  ensure(&dir)?;
  let path = dir.join(if r.preview {
    "preview.png"
  } else {
    "frame.png"
  });
  let tmp = tempfile::NamedTempFile::new_in(dir)?;
  Pixbuf::from_mut_slice(data, Colorspace::Rgb, false, 8, w, h, w * 3)
    .savev(tmp.path(), "png", &[("compression", "1")])
    .map_err(io::Error::other)?;
  tmp.persist(&path)?;
  if r.scheduled {
    println!(
      "{}",
      json!({"url": uri(&path), "next": next_frame(&r, alt)?})
    );
  } else {
    println!("{}", uri(&path));
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn midnight_rotation_is_once_per_local_date() {
    let mut state = Library {
      mode: "daylight".into(),
      daylight_date: "2026-12-31".into(),
      ..Default::default()
    };
    advance(&mut state, "2027-01-01".into());
    assert!(state.rules.is_empty());
    state.midnight_rotation = true;
    advance(&mut state, "2026-12-31".into());
    assert!(state.rules.is_empty());
    for (i, expected) in SCENES.iter().cycle().skip(1).take(SCENES.len()).enumerate() {
      let day = format!("2027-01-{:02}", i + 3);
      advance(&mut state, day.clone());
      let mut restored: Library = serde_json::from_value(json!(state)).unwrap();
      advance(&mut restored, day);
      assert_eq!(
        restored.rules.get("daylight").map_or("", String::as_str),
        *expected
      );
    }
  }
  #[test]
  fn scenes_leave_sky_open() {
    for id in [
      "scene:anse",
      "scene:sossusvlei",
      "scene:iguazu",
      "scene:zhangjiajie",
    ] {
      let p = landscape(art(id).unwrap(), 640, 360).unwrap();
      let bytes = p.read_pixel_bytes();
      assert_eq!(bytes[320 * 4 + 3], 0);
      assert_eq!(bytes[359 * p.rowstride() as usize + 320 * 4 + 3], 255);
    }
  }
  #[test]
  fn adaptive_schedule() {
    let mut r = Request {
      time: 1718971200000,
      latitude: 0.,
      longitude: 0.,
      source: String::new(),
      preview: false,
      scheduled: true,
    };
    for (hour, minutes) in [(0, 15), (6, 1), (7, 3), (12, 10), (18, 1)] {
      r.time = 1718971200000 + (hour - 12) * 3_600_000;
      let alt = solar(&r, r.time).unwrap().0;
      assert_eq!(next_frame(&r, alt).unwrap(), r.time + minutes * 60_000);
    }
    r.time = 1718971200000 - 410 * 60_000;
    let alt = solar(&r, r.time).unwrap().0;
    assert!(alt < -10.);
    let next = next_frame(&r, alt).unwrap();
    assert!(next < r.time + 15 * 60_000);
    assert!(solar(&r, next).unwrap().0 >= -10.);
  }

  #[test]
  fn june_solstice() {
    let mut r = Request {
      time: 1718971200000,
      latitude: 0.,
      longitude: 0.,
      source: String::new(),
      preview: true,
      scheduled: false,
    };
    assert!((solar(&r, r.time).unwrap().0 - 66.55).abs() < 1.);
    r.longitude = 180.;
    assert!(solar(&r, r.time).unwrap().0 < -65.);
    r.latitude = 90.;
    assert!(solar(&r, r.time).unwrap().0 > 23.);
    r.latitude = 91.;
    assert!(solar(&r, r.time).is_err());
  }
}
