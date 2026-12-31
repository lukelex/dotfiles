use super::*;
use chrono::{DateTime, Datelike, Timelike};
use gdk_pixbuf::{prelude::PixbufLoaderExt, PixbufLoader};

#[cfg(test)]
mod bench;
mod canyon;
mod clouds;
mod fog;
mod lightning;
mod fuji;
mod illustration;
mod moonlight;
mod relief;
mod season;
mod shore;
mod snow;
mod sunlight;
mod terrain;
mod tuscany;
use terrain::Terrain;

pub(super) const SCENES: [&str; 19] = [
  "",
  "scene:anse",
  "scene:sossusvlei",
  "scene:iguazu",
  "scene:zhangjiajie",
  "scene:lofoten",
  "scene:fuji",
  "scene:reynisfjara",
  "scene:bora-bora",
  "scene:dolomites",
  "scene:milford",
  "scene:highlands",
  "scene:tuscany",
  "scene:patagonia",
  "scene:algonquin",
  "scene:geiranger",
  "scene:jokulsarlon",
  "scene:arashiyama",
  "scene:grand-canyon",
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

pub(super) const COLLECTIONS: &[(&str, &[&str])] = &[
  (
    "Mountains",
    &[
      "",
      "scene:zhangjiajie",
      "scene:lofoten",
      "scene:fuji",
      "scene:dolomites",
      "scene:milford",
      "scene:highlands",
      "scene:patagonia",
      "scene:geiranger",
      "scene:jokulsarlon",
    ],
  ),
  (
    "Tropical",
    &["scene:anse", "scene:iguazu", "scene:bora-bora"],
  ),
  (
    "Forests",
    &[
      "",
      "scene:zhangjiajie",
      "scene:milford",
      "scene:algonquin",
      "scene:arashiyama",
    ],
  ),
  (
    "Coastal",
    &[
      "scene:anse",
      "scene:lofoten",
      "scene:reynisfjara",
      "scene:bora-bora",
      "scene:milford",
      "scene:geiranger",
      "scene:jokulsarlon",
    ],
  ),
  ("Deserts", &["scene:sossusvlei", "scene:grand-canyon"]),
];

fn pool(state: &Library) -> Vec<&'static str> {
  let scenes = if state.landscape_collection.is_empty() {
    &SCENES[..]
  } else {
    COLLECTIONS
      .iter()
      .find(|(name, _)| *name == state.landscape_collection)
      .map_or(&[][..], |(_, members)| *members)
  };
  scenes
    .iter()
    .copied()
    .filter(|id| {
      let choice = state.landscape_choices.get(*id).map(String::as_str);
      choice != Some("exclude") && (!state.landscape_favorites_only || choice == Some("favorite"))
    })
    .collect()
}

pub(super) fn validate_pool(state: &Library) -> io::Result<()> {
  if pool(state).len() < 2 {
    return Err(invalid(
      "Keep at least two landscapes in the midnight rotation.",
    ));
  }
  Ok(())
}

// Give matches three entries in the draw. Only duplicate scenes that
// survived the collection, favorites, exclusions and current-scene filters.
fn weight_weather(eligible: &mut Vec<&'static str>, icon: &str) {
  let preferred: &[&str] = match icon {
    "cloud-snow" => &["", "scene:fuji", "scene:dolomites"],
    "cloud-fog" => &["scene:zhangjiajie", "scene:highlands", "scene:milford"],
    "sun" | "moon" => &["scene:anse", "scene:bora-bora", "scene:tuscany"],
    "cloud-drizzle" | "cloud-rain" | "cloud-lightning" => {
      &["scene:iguazu", "scene:arashiyama", "scene:geiranger"]
    }
    "cloud" | "cloud-sun" | "cloud-moon" => {
      &["scene:lofoten", "scene:reynisfjara", "scene:patagonia"]
    }
    _ => return,
  };
  for i in 0..eligible.len() {
    let id = eligible[i];
    if preferred.contains(&id) {
      eligible.extend([id, id]);
    }
  }
}

// Persist the last local date alongside the rule under the collection lock.
// A missed midnight advances once, even after several days away.
pub(super) fn advance(state: &mut Library, date: String, icon: &str) {
  if state.mode != "daylight" || !state.midnight_rotation || date <= state.daylight_date {
    return;
  }
  let current = state.rules.get("daylight").map_or("", String::as_str);
  let mut eligible = pool(state);
  eligible.retain(|id| *id != current);
  let next = if state.landscape_shuffle {
    if state.landscape_weather {
      weight_weather(&mut eligible, icon);
    }
    fastrand::choice(eligible)
  } else {
    let start = SCENES
      .iter()
      .position(|id| *id == current)
      .map_or(0, |i| i + 1);
    SCENES
      .into_iter()
      .cycle()
      .skip(start)
      .take(SCENES.len())
      .find(|id| eligible.contains(id))
  };
  state.daylight_date = date;
  let Some(next) = next else { return };
  if next.is_empty() {
    state.rules.remove("daylight");
  } else {
    state.rules.insert("daylight".into(), next.into());
  }
}
use gdk_pixbuf::Pixbuf;

pub(super) fn art(source: &str) -> Option<&'static [u8]> {
  match source {
    "scene:anse" => Some(include_bytes!("anse.svg")),
    "scene:sossusvlei" => Some(include_bytes!("sossusvlei.svg")),
    "scene:iguazu" => Some(include_bytes!("iguazu.svg")),
    "scene:zhangjiajie" => Some(include_bytes!("zhangjiajie.svg")),
    "scene:arashiyama" => Some(include_bytes!("arashiyama.svg")),
    _ => None,
  }
}

// Keep the original 1600×900 drawing in square pixels. Widen the view
// on panoramas; on narrow screens balance a closer crop with extra sky.
struct View {
  left: f64,
  span: f64,
  height: f64,
}
impl View {
  fn new(w: i32, h: i32, terrain: Terrain) -> Self {
    let ratio = w as f64 * 9. / (h as f64 * 16.);
    let span = ratio.max(0.68);
    let focus = if span >= 1. {
      0.5
    } else {
      match terrain {
        Terrain::Seychelles => 0.12,
        Terrain::Fjord => 0.32,
        Terrain::Dunes | Terrain::Iceland => 0.32,
        Terrain::Fuji => 0.63,
        _ => 0.5,
      }
    };
    Self {
      left: (1. - span) * focus,
      span,
      height: span / ratio,
    }
  }
  fn x(&self, x: f64) -> f64 {
    self.left + x * self.span
  }
  fn y(&self, y: f64) -> f64 {
    1. + (y - 1.) * self.height
  }
}

fn landscape(svg: &[u8], w: i32, h: i32, view: &View) -> io::Result<Pixbuf> {
  let loader = PixbufLoader::with_type("svg").map_err(io::Error::other)?;
  loader.set_size(w, h);
  let adapted;
  let source = if view.span == 1. && view.height == 1. {
    svg
  } else {
    let header = format!(
      "width=\"{w}\" height=\"{h}\" viewBox=\"{} {} {} {}\"",
      view.left * 1600.,
      (1. - view.height) * 900.,
      view.span * 1600.,
      view.height * 900.
    );
    adapted = std::str::from_utf8(svg)
      .map_err(io::Error::other)?
      .replacen(
        "width=\"1600\" height=\"900\" viewBox=\"0 0 1600 900\"",
        &header,
        1,
      );
    adapted.as_bytes()
  };
  loader.write(source).map_err(io::Error::other)?;
  loader.close().map_err(io::Error::other)?;
  loader
    .pixbuf()
    .filter(|p| p.width() == w && p.height() == h && p.n_channels() == 4)
    .ok_or_else(|| invalid("Invalid landscape layer"))
}

#[derive(Deserialize)]
struct Output {
  name: String,
  width: u32,
  height: u32,
}

#[derive(Deserialize)]
struct Request {
  time: i64,
  #[serde(default = "unspecified")]
  latitude: f64,
  #[serde(default = "unspecified")]
  longitude: f64,
  source: String,
  preview: bool,
  #[serde(default)]
  scheduled: bool,
  #[serde(default)]
  weather: String,
  #[serde(default)]
  observation: Option<(i64, String)>,
  #[serde(default, rename = "temperatureC")]
  temperature: Option<f64>,
  #[serde(default)]
  humidity: Option<f64>,
  #[serde(skip)]
  pack: Option<snow::Pack>,
  #[serde(skip)]
  mist: f64,
  #[serde(skip)]
  cloud_cover: Option<f64>,
  #[serde(skip)]
  damp: f64,
  #[serde(skip)]
  droplets: f64,
  #[serde(default, rename = "seasonDate")]
  season_date: String,
  #[serde(default)]
  ambient: bool,
  #[serde(default)]
  displays: Vec<Output>,
}

fn unspecified() -> f64 {
  f64::NAN
}

// zone.tab uses signed DDMM[SS] latitude and DDDMM[SS] longitude.
fn zone_location(table: &str, zone: &str) -> Option<(f64, f64)> {
  fn degrees(value: &str, width: usize) -> Option<f64> {
    let sign = match value.as_bytes().first()? {
      b'-' => -1.,
      b'+' => 1.,
      _ => return None,
    };
    let d = value.get(1..=width)?.parse::<f64>().ok()?;
    let m = value.get(width + 1..width + 3)?.parse::<f64>().ok()?;
    let s = match value.get(width + 3..)? {
      "" => 0.,
      seconds => seconds.parse::<f64>().ok()?,
    };
    Some(sign * (d + m / 60. + s / 3600.))
  }
  let coords = table.lines().find_map(|line| {
    let mut fields = line.split('\t');
    let coords = fields.nth(1)?;
    (fields.next()? == zone).then_some(coords)
  })?;
  let (lat, lon) = coords.split_at(coords.get(1..)?.find(['+', '-'])? + 1);
  Some((degrees(lat, 2)?, degrees(lon, 3)?))
}

pub(super) fn local_location(time: i64) -> (f64, f64) {
  let zone = gdk_pixbuf::glib::TimeZone::local();
  let table = fs::read_to_string("/usr/share/zoneinfo/zone.tab").unwrap_or_default();
  zone_location(&table, &zone.identifier()).unwrap_or_else(|| {
    // Fixed-offset zones have no representative city. Center daylight on local noon.
    let interval = zone.find_interval(gdk_pixbuf::glib::TimeType::Universal, time / 1000);
    let longitude = zone.offset(interval) as f64 / 240.;
    (0., (longitude + 180.).rem_euclid(360.) - 180.)
  })
}

fn request_at_location(input: &str) -> io::Result<Request> {
  let mut r: Request = serde_json::from_str(input)?;
  if r.latitude.is_nan() && r.longitude.is_nan() {
    (r.latitude, r.longitude) = local_location(r.time);
  } else if r.latitude.is_nan() || r.longitude.is_nan() {
    return Err(invalid("Expected both latitude and longitude"));
  }
  Ok(r)
}

// Prefer the active physical mode: fractional scaling can round Qt's
// logical screen size. Qt's pixel dimensions remain the fallback.
fn resolutions(outputs: &[Output]) -> io::Result<Vec<((i32, i32), Vec<String>)>> {
  if outputs.len() > 32 {
    return Err(invalid("Too many daylight displays."));
  }
  let modes = display::native_sizes();
  let mut groups = BTreeMap::<_, Vec<_>>::new();
  let mut seen = HashSet::new();
  let mut total = 0u64;
  for output in outputs {
    display::validate_output(&output.name)?;
    if !seen.insert(&output.name) {
      return Err(invalid("Duplicate daylight display."));
    }
    let (w, h) = modes
      .get(&output.name)
      .copied()
      .unwrap_or((output.width, output.height));
    size(w, h)?;
    if w * h > 36_000_000 {
      return Err(invalid("Unsupported daylight resolution."));
    }
    let group = groups.entry((w as i32, h as i32)).or_default();
    if group.is_empty() {
      total += u64::from(w) * u64::from(h);
    }
    if total > 100_000_000 {
      return Err(invalid("Combined daylight resolution is too large."));
    }
    group.push(output.name.clone());
  }
  let mut groups: Vec<_> = groups.into_iter().collect();
  groups.sort_by_key(|((w, h), _)| std::cmp::Reverse(w * h));
  Ok(groups)
}

// Sample slow, bounded changes only when producing a still. Each offset
// stays fixed across the shorter twilight renders in the same time slot.
#[derive(Default, Debug, PartialEq)]
struct Ambient {
  clouds: f64,
  mist: f64,
  water: f64,
  aurora_ms: i64,
}

impl Ambient {
  fn at(time: i64, enabled: bool) -> Self {
    if !enabled {
      return Self::default();
    }
    let wave = |minutes: i64, slots: i64| {
      let slot = time.div_euclid(minutes * 60_000).rem_euclid(slots);
      (std::f64::consts::TAU * slot as f64 / slots as f64).sin()
    };
    Self {
      clouds: 0.012 * (1. + wave(10, 24)),
      mist: 0.018 * (1. + wave(15, 16)),
      water: 0.0012 * wave(10, 14),
      aurora_ms: (wave(5, 18) * 900_000.) as i64,
    }
  }
}

#[derive(Default)]
struct Weather {
  cover: f64,
  fog: f64,
  rain: f64,
  snow: bool,
  settled: f64,
  clear: bool,
}

impl Weather {
  fn from_icon(icon: &str) -> Self {
    let mut w = Self::default();
    w.cover = match icon {
      "sun" | "moon" => {
        w.clear = true;
        0.
      }
      "cloud-sun" | "cloud-moon" => 0.38,
      "cloud" => 0.88,
      "cloud-fog" => {
        w.fog = 0.8;
        0.75
      }
      "cloud-snow" => {
        w.snow = true;
        w.settled = 1.;
        w.fog = 0.32;
        0.84
      }
      "cloud-drizzle" | "cloud-rain" | "cloud-lightning" => {
        w.rain = match icon {
          "cloud-drizzle" => 0.32,
          "cloud-rain" => 0.72,
          _ => 1.,
        };
        w.fog = 0.25 * w.rain;
        0.7 + 0.3 * w.rain
      }
      _ => 0.,
    };
    w
  }

  fn row(&self, y: f64, air: Color, ice: Color) -> impl FnMut(Color, f64, bool, f64) -> Color + '_ {
    let mut fog = texture_line(y * 23.);
    let mut streaks = texture_line(y * 46.);
    let mut sheen = texture_line(y * 340.);
    let mut drift = texture_line(y * 43.);
    let mut flakes = texture_line(y * 220.);
    move |mut color, x, ground, fog_bank| {
      if self.cover == 0. && self.fog == 0. {
        return color;
      }
      color = clouds::grade(color, self.cover);
      if self.fog > 0. {
        let haze = self.fog
          * (0.65 + 0.35 * fog(x * 5.))
          * (0.32 + 0.8 * fog_bank)
          * (1. - 0.72 * smooth((y - 0.5) / 0.5));
        color = mix(color, air, haze);
      }
      if self.rain > 0. {
        let wet = if ground {
          self.rain * smooth((y - 0.29) / 0.57)
        } else {
          0.
        };
        let streak = streaks((x + y * 0.12) * 1100.);
        color = color.map(|v| v * (1. - 0.22 * wet));
        let sheen = if wet > 0. {
          smooth((sheen(x * 27.) - 0.6) / 0.4)
        } else {
          0.
        };
        color = mix(
          color,
          ice,
          0.24 * wet * sheen + self.rain * 0.32 * smooth((streak - 0.76) / 0.24),
        );
      }
      if self.snow {
        let settled = if ground && y > 0.69 {
          let drift = drift(x * 19.);
          smooth((y - 0.78 + 0.09 * drift) / 0.23)
        } else {
          0.
        };
        let flakes = smooth((flakes(x * 390.) - 0.895) / 0.105);
        color = mix(color, ice, 0.5 * self.settled * settled + 0.5 * flakes);
      }
      color
    }
  }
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

struct Moon {
  x: f64,
  y: f64,
  altitude: f64,
  fraction: f64,
  visible: f64,
  direction: [f64; 3],
  rotation: (f64, f64),
}

// Truncated Meeus lunar series, degrees from J2000. Accuracy is intended
// for landscape lighting, not predicting occultations or exact rise times.
fn moon(time: i64, latitude: f64, longitude: f64) -> Moon {
  let d = time as f64 / 86400000. - 10957.5;
  let rad = f64::to_radians;
  let anomaly = rad(134.963 + 13.06499295 * d);
  let elong = rad(297.85 + 12.19074912 * d);
  let f = rad(93.272 + 13.22935024 * d);
  let m = rad(357.529 + 0.98560028 * d);
  let lon = rad(
    218.316
      + 13.17639648 * d
      + 6.289 * anomaly.sin()
      + 1.274 * (2. * elong - anomaly).sin()
      + 0.658 * (2. * elong).sin()
      + 0.214 * (2. * anomaly).sin()
      - 0.186 * m.sin()
      - 0.114 * (2. * f).sin(),
  );
  let lat = rad(
    5.128 * f.sin()
      + 0.28 * (anomaly + f).sin()
      + 0.277 * (anomaly - f).sin()
      + 0.173 * (2. * elong - f).sin(),
  );
  let sun = rad(280.466 + 0.98564736 * d + 1.915 * m.sin() + 0.02 * (2. * m).sin());
  let (s, c) = rad(23.4393 - 0.000000356 * d).sin_cos();
  let equatorial = |l: f64, b: f64| {
    let y = l.sin() * b.cos() * c - b.sin() * s;
    (
      y.atan2(l.cos() * b.cos()),
      (l.sin() * b.cos() * s + b.sin() * c).asin(),
    )
  };
  let (ra, dec) = equatorial(lon, lat);
  let (sun_ra, sun_dec) = equatorial(sun, 0.);
  let h = rad(280.460618 + 360.985647366 * d + longitude) - ra;
  let phi = rad(latitude);
  let altitude = (phi.sin() * dec.sin() + phi.cos() * dec.cos() * h.cos())
    .clamp(-1., 1.)
    .asin();
  let apparent = altitude.to_degrees() - 0.95 * altitude.cos();
  // Rotate the bright limb from celestial north to the local vertical.
  let delta = sun_ra - ra;
  let limb = delta
    .sin()
    .atan2(sun_dec.tan() * dec.cos() - dec.sin() * delta.cos());
  let tilt = h.sin().atan2(phi.tan() * dec.cos() - dec.sin() * h.cos());
  let z = -(lon - sun).cos() * lat.cos();
  let side = (1. - z * z).sqrt();
  Moon {
    x: 0.5 + 0.31 * h.sin() * dec.cos(),
    y: 0.57 - 0.46 * (apparent / 55.).tanh(),
    altitude: apparent,
    fraction: (1. + z) / 2.,
    visible: smooth(apparent / 5.),
    direction: [-side * (limb - tilt).sin(), -side * (limb - tilt).cos(), z],
    rotation: tilt.sin_cos(),
  }
}

// Look ahead so a long nighttime interval ends as soon as twilight begins.
fn next_frame(r: &Request, alt: f64) -> io::Result<i64> {
  let interval = |angle: f64| match angle {
    a if a < -10. => 15,
    a if a <= 10. => 1,
    a if a < 21. => 3,
    _ => 10,
  };
  let mut minutes = interval(alt);
  if r.ambient && SCENES.contains(&r.source.as_str()) {
    let terrain = Terrain::new(&r.source);
    if matches!(terrain, Terrain::Lofoten | Terrain::Glacier) && alt < -4. {
      minutes = minutes.min(5);
    } else if terrain.shore() < 1. || terrain == Terrain::Iguazu {
      minutes = minutes.min(10);
    }
  }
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

// Keep detail anchored to the landscape across resolutions and refreshes.
fn texture(x: f64, y: f64) -> f64 {
  // The saturated cell index also gives the integer part. Negative
  // coordinates clamp to zero in smooth(), just as negative fractions do.
  let (ix, iy) = (x as u32, y as u32);
  let i = ix + 8192 * iy;
  let t = smooth(x - ix as f64);
  let line = |j| noise(j) * (1. - t) + noise(j + 1) * t;
  let a = line(i);
  a + (line(i + 8192) - a) * smooth(y - iy as f64)
}

// Adjacent samples on the same scanline usually share all four lattice
// values. Keep interpolation in the same order as texture().
fn texture_line(y: f64) -> impl FnMut(f64) -> f64 {
  let iy = y as u32;
  let ty = smooth(y - iy as f64);
  let mut last = u32::MAX;
  let mut cell = [0.; 4];
  move |x| {
    let ix = x as u32;
    if ix != last {
      last = ix;
      let i = ix + 8192 * iy;
      cell = [noise(i), noise(i + 1), noise(i + 8192), noise(i + 8193)];
    }
    let t = smooth(x - ix as f64);
    let a = cell[0] * (1. - t) + cell[1] * t;
    let b = cell[2] * (1. - t) + cell[3] * t;
    a + (b - a) * ty
  }
}

// The smallest cloud spans 1/48 of the canvas. Sample its density at
// least eight times across that distance and interpolate visible spans.
fn cloud_line(
  v: f64,
  offset: f64,
  span: f64,
  width: usize,
  exact: bool,
) -> impl FnMut(usize, f64) -> f64 {
  let mut large = texture_line(v * 19.);
  let mut medium = texture_line(v * 48.);
  let mut small = texture_line(v * 120.);
  let mut sample = move |u| large(u * 6.) * 0.55 + medium(u * 15.) * 0.30 + small(u * 48.) * 0.15;
  let stride = if exact {
    1
  } else {
    ((width as f64 / span / 384.) as usize).max(1)
  };
  let inv = 1. / stride as f64;
  let mut end = None;
  let mut right = 0.;
  let mut slope = 0.;
  move |col, x| {
    if stride == 1 {
      return sample(x);
    }
    if let Some(last) = end {
      if col < last {
        return right - (last - col) as f64 * slope;
      }
    }
    let left = if end == Some(col) { right } else { sample(x) };
    end = Some(col + stride);
    right = sample((col + stride) as f64 / width as f64 * span + offset);
    slope = (right - left) * inv;
    left
  }
}

// Compress distant waves toward the shore. Anchor the pattern to the
// landscape so changing display resolution doesn't change the reflection.
fn water_row(y: f64, shore: f64) -> (f64, f64, f64) {
  let distance = (y - shore).max(0.);
  let depth = (distance / (1. - shore).max(0.01)).min(1.);
  let phase = distance * (940. - 310. * depth);
  let wave = 0.68 * texture(17., phase) + 0.32 * texture(5., phase * 0.29);
  (
    depth,
    phase,
    (wave - 0.5) * distance * (0.12 + 0.21 * depth),
  )
}

// Horizontal positions are shared by the sky and every displaced water row.
struct Column {
  x: f64,
  moon_dx: f64,
  star: u32,
}

fn mirror_line(
  line: &mut [u8],
  reflected: &[u8],
  columns: &[Column],
  mut sample: impl FnMut(f64) -> (usize, f64),
  mut shade: impl FnMut(Color, usize, f64, f64) -> Color,
) {
  let stride = line.len();
  let last = reflected.len() / stride - 1;
  for (col, (out, column)) in line.chunks_exact_mut(3).zip(columns).enumerate() {
    let x = column.x;
    let (row, wave) = sample(x);
    let offset = row.min(last) * stride + col * 3;
    let image = std::array::from_fn(|i| reflected[offset + i] as f64);
    let c = shade(image, col, x, wave);
    for (dst, channel) in out.iter_mut().zip(c) {
      *dst = (channel + 0.5) as u8;
    }
  }
}

fn glint(base: Color, light: Color, dx: f64, wave: f64, intensity: f64, scale: f64) -> Color {
  if intensity == 0. {
    return base;
  }
  let reflection = smooth((wave - 0.38) / 0.55) / (1. + 220. * dx * dx * scale * scale);
  mix(base, light, intensity * (0.86 * reflection + 0.08 * wave))
}

// Width of the silver path at the distant bank and in the foreground.
// Keep the surf below Iceland's sand mask and the falls in their own pool.
fn moon_trail(terrain: Terrain, depth: f64) -> f64 {
  use Terrain::*;
  let (far, spread) = match terrain {
    Alpine => (0.38, 0.61),
    Fuji | Algonquin => (0.31, 0.54),
    Milford | Fjord => (0.43, 0.75),
    Highlands | Patagonia => (0.48, 0.86),
    Glacier => (0.36, 0.68),
    Lagoon => (0.60, 1.12),
    Seychelles | Lofoten => (0.57, 1.26),
    _ => return 0.,
  };
  far + spread * smooth(depth)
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

pub(super) fn gallery(request: &str, inspect: bool) -> io::Result<()> {
  let mut r = request_at_location(request)?;
  let dir = xdg("XDG_CACHE_HOME", ".cache")?.join("qs-daylight/gallery");
  ensure(&dir)?;
  let _guard = lock(&dir.join("gallery.lock"))?;
  if inspect {
    let path = dir.join("inspect.png");
    let (w, h) = if r.displays.is_empty() {
      (1920, 1080)
    } else {
      resolutions(&r.displays)?[0].0
    };
    paint(&r, &path, w, h)?;
    println!("{}", uri(&path));
    return Ok(());
  }
  // One bounded cache entry per scene. Invalidate on renderer upgrades.
  let version = fs::metadata(env::current_exe()?)?.modified()?;
  let mut frames = vec![];
  let custom = (!SCENES.contains(&r.source.as_str())).then(|| r.source.clone());
  for (i, id) in SCENES.into_iter().chain(custom.as_deref()).enumerate() {
    r.source = id.into();
    let path = dir.join(format!("{i}.png"));
    let marker = dir.join(format!("{i}.key"));
    let key = format!(
      "{:x}",
      Sha256::digest(format!(
        "{version:?}:{id}:{}:{}:{}:{}:{}:{}",
        r.time, r.latitude, r.longitude, r.weather, r.season_date, r.ambient
      ))
    );
    if i >= SCENES.len()
      || !path.is_file()
      || fs::read_to_string(&marker).ok().as_ref() != Some(&key)
    {
      if let Err(e) = paint(&r, &path, 384, 216) {
        if i < SCENES.len() {
          return Err(e);
        }
        frames.push(String::new());
        continue;
      }
      fs::write(marker, key)?;
    }
    frames.push(uri(&path));
  }
  println!("{}", json!(frames));
  Ok(())
}

// Keep only the last rain observation, shared by all monitors.
// Cache failures must never prevent a scheduled frame.
fn rain_history(r: &Request, dir: &Path) -> (f64, f64) {
  let Some((observed, city)) = &r.observation else {
    return (0., 0.);
  };
  let now = r.time.div_euclid(1000);
  let weather = Weather::from_icon(&r.weather);
  if !r.scheduled
    || r.preview
    || city.is_empty()
    || *observed > now
    || now.saturating_sub(*observed) >= 1200
    || (!weather.clear && weather.cover == 0.)
  {
    return (0., 0.);
  }
  let path = dir.join("last-rain.json");
  let previous: Option<(i64, String, f64)> = fs::read(&path)
    .ok()
    .and_then(|bytes| serde_json::from_slice(&bytes).ok());
  if weather.rain > 0. {
    let record = (*observed, city.clone(), weather.rain);
    if previous.as_ref() != Some(&record) {
      // Disposable cache: atomic replacement without forcing a disk flush.
      if let Ok(mut tmp) = tempfile::NamedTempFile::new_in(dir) {
        if serde_json::to_writer(&mut tmp, &record).is_ok() {
          let _ = tmp.persist(path);
        }
      }
    }
    return (0., 0.);
  }
  let Some((last, location, amount)) = previous else {
    return (0., 0.);
  };
  if location != *city || last > *observed || weather.snow {
    return (0., 0.);
  }
  let age = now.saturating_sub(last) as f64;
  let rain = amount.clamp(0., 1.);
  let droplets = if matches!(r.weather.as_str(), "sun" | "cloud-sun") {
    rain * smooth(1. - age / 2700.)
  } else {
    0.
  };
  (rain * smooth(1. - age / 5400.), droplets)
}

// Project a faint arc opposite the illustrated sun. Its center sinks below
// the horizon as the sun climbs. Only the narrow band needs color blending.
fn rainbow(c: Color, dx: f64, dy: f64, strength: f64) -> Color {
  if strength == 0. {
    return c;
  }
  let d = (dx * dx + dy * dy - 0.46 * 0.46) / 0.022;
  if d.abs() >= 1. {
    return c;
  }
  let green = [165., 248., 183.];
  let tint = if d < 0. {
    mix(green, [162., 134., 255.], smooth(-d * 1.6))
  } else {
    mix(green, [255., 135., 93.], smooth(d * 1.6))
  };
  mix(c, tint, strength * smooth(1. - d.abs().powi(2)))
}

pub(super) fn render(request: &str) -> io::Result<()> {
  let mut r = request_at_location(request)?;
  let dir = xdg("XDG_CACHE_HOME", ".cache")?.join("qs-daylight");
  ensure(&dir)?;
  (r.damp, r.droplets) = rain_history(&r, &dir);
  r.pack = snow::load(&r, &dir);
  r.mist = fog::remaining(&r, &dir);
  r.cloud_cover = clouds::load(&r, &dir);
  if let Some(pack) = r.pack {
    r.damp = r.damp.max(pack.wet);
  }
  let path = dir.join(if r.preview {
    "preview.png"
  } else {
    "frame.png"
  });
  let mut native = BTreeMap::new();
  let (w, h) = if r.preview {
    (640, 360)
  } else if r.displays.is_empty() {
    (3200, 1800)
  } else {
    let groups = resolutions(&r.displays)?;
    for (slot, ((w, h), names)) in groups.iter().enumerate().skip(1) {
      paint(&r, &dir.join(format!("frame-{slot}.png")), *w, *h)?;
      for name in names {
        native.insert(name.clone(), slot);
      }
    }
    groups[0].0
  };
  let alt = paint(&r, &path, w, h)?;
  if r.scheduled {
    println!(
      "{}",
      json!({"url": uri(&path), "native":native, "next": next_frame(&r, alt)?})
    );
  } else {
    println!("{}", uri(&path));
  }
  Ok(())
}

pub(super) fn showcase(request: Value, path: &Path) -> io::Result<()> {
  paint(&serde_json::from_value(request)?, path, 1600, 900).map(|_| ())
}

// The farthest spires in zhangjiajie.svg have 44% opacity. That encodes
// atmospheric distance, not holes in the rock. Only the antialiased edges
// should reveal any of the sky behind them.
fn pillar_coverage(alpha: u8) -> f64 {
  (alpha as f64 / 112.).min(1.)
}

// Keep the caller busy and take short bands: a row with rays through
// the pillars costs much more than a row of opaque foreground.
fn render_rows(data: &mut [u8], stride: usize, paint: impl Fn(usize, &mut [u8]) + Sync) {
  let rows = data.len() / stride;
  // Leave headroom for the compositor. Beyond six workers, PNG encoding
  // dominates and extra cores buy little on the desktop benchmark.
  let limit = if data.len() >= 12_000_000 { 6 } else { 4 };
  let threads = std::thread::available_parallelism().map_or(1, |n| n.get().div_ceil(2).min(limit));
  if threads == 1 || rows < 64 || data.len() < 1_000_000 {
    return paint(0, data);
  }
  let bands = std::sync::Mutex::new(data.chunks_mut(stride * 32).enumerate());
  let work = || loop {
    let next = bands.lock().unwrap().next();
    let Some((n, chunk)) = next else { break };
    paint(n * 32, chunk);
  };
  std::thread::scope(|scope| {
    for _ in 1..threads {
      scope.spawn(work);
    }
    work();
  });
}

// A ray's column indices depend only on x, its row indices only on y.
fn ray_axis(index: usize, size: usize, target: f64) -> [usize; 32] {
  let p = index as f64 / size as f64;
  std::array::from_fn(|step| {
    let t = (step + 1) as f64 / 32.;
    (((p + (target - p) * t) * size as f64) as usize).min(size - 1)
  })
}

// The twilight band lingers below the solar horizon. Sample the gradient
// once per scanline, including the displaced rows reflected in the lake.
fn twilight(alt: f64) -> f64 {
  smooth((alt + 13.) / 8.) * smooth((6. - alt) / 11.)
}

// Sample across the disc to soften the reflection as it passes a
// ridge. Ambient sky light remains even when the disc is hidden.
fn disc_clearance(ridges: &[[f64; 5]], view: &View, x: f64, y: f64, aspect: f64) -> f64 {
  let radius = 0.041;
  let mut visible = 0.;
  for i in -8..=8 {
    let u = i as f64 / 8.;
    let col = (((x + u * radius / aspect) * ridges.len() as f64) as usize).min(ridges.len() - 1);
    let top = ridges[col].iter().copied().fold(1., f64::min);
    let half = radius * view.height * (1. - u * u).sqrt().max(0.1);
    visible += smooth(0.5 + (top - view.y(y)) / (2. * half));
  }
  visible / 17.
}

// Surface readings only approximate the likelihood of suspended ice crystals.
fn sun_pillar(r: &Request, alt: f64, direct: f64) -> f64 {
  let (Some(temp), Some(humidity), Some((stamp, city))) =
    (r.temperature, r.humidity, &r.observation)
  else {
    return 0.;
  };
  if !r.scheduled
    || r.preview
    || city.is_empty()
    || !(0..1200).contains(&r.time.div_euclid(1000).saturating_sub(*stamp))
    || !matches!(r.weather.as_str(), "sun" | "cloud-sun")
    || !(-90. ..0.).contains(&temp)
    || !(70. ..=100.).contains(&humidity)
  {
    return 0.;
  }
  0.36
    * smooth(-temp / 10.)
    * smooth((humidity - 70.) / 20.)
    * smooth(alt / 3.)
    * smooth((15. - alt) / 9.)
    * direct
}

fn paint(r: &Request, path: &Path, w: i32, h: i32) -> io::Result<f64> {
  // Specialize the pixel loop: dispersing clouds don't need the regular
  // precipitation shader, and normal frames don't need a second sky path.
  if matches!(r.weather.as_str(), "sun" | "moon") && r.cloud_cover.is_some_and(|c| c > 0.) {
    paint_frame::<true>(r, path, w, h)
  } else {
    paint_frame::<false>(r, path, w, h)
  }
}

fn paint_frame<const CLEARING: bool>(r: &Request, path: &Path, w: i32, h: i32) -> io::Result<f64> {
  let (alt, hour) = solar(r, r.time)?;
  let mut weather = Weather::from_icon(&r.weather);
  if let Some(pack) = r.pack {
    weather.settled = pack.open;
  }
  let snowy = weather.snow || r.pack.is_some_and(|p| p.sheltered > 0.);
  let cover = r.cloud_cover.unwrap_or(weather.cover);
  let direct = 1. - cover;
  // Keep the fast clear-sky reflection path while the last clouds disperse.
  if !CLEARING {
    weather.cover = cover;
  }
  let surface_weather = !CLEARING && (weather.cover > 0. || weather.fog > 0.);
  let cloud_fade = if r.cloud_cover.is_some() {
    smooth(cover / 0.38)
  } else {
    1.
  };
  let daylight = smooth((alt + 10.) / 26.);
  let gold = smooth((alt + 10.) / 10.) * smooth((21. - alt) / 21.);
  let moon = moon(r.time, r.latitude, r.longitude);
  let lunar = moon.visible * moon.fraction * direct;
  let air = mix([32., 43., 66.], [195., 209., 220.], daylight);
  let ice = mix([89., 110., 145.], [244., 249., 255.], daylight);
  let night = 1. - daylight;
  let blue = twilight(alt) * (1. - cover * 0.68);
  let top = mix(
    mix([3., 5., 17.], [10., 17., 44.], lunar),
    [56., 143., 206.],
    daylight,
  );
  let top = mix(top, [30., 43., 100.], blue * 0.78);
  let horizon = mix(
    mix(
      mix([23., 32., 62.], [65., 81., 125.], lunar),
      [225., 245., 244.],
      daylight,
    ),
    [255., 168. - 23. * hour.sin(), 97.],
    gold * (1. - 0.65 * cover),
  );
  let horizon = mix(horizon, [242., 132., 141.], blue * 0.52);
  let pillars = r.source == "scene:zhangjiajie";
  let falls = r.source == "scene:iguazu";
  let dunes = r.source == "scene:sossusvlei";
  let light_x = if alt > 0. {
    0.5 + 0.31 * hour.sin()
  } else {
    moon.x
  };
  let highlight = mix(
    [168., 207., 255.],
    [255., 247. - gold * 44., 198. - gold * 65.],
    daylight,
  );
  let sun_x = 0.5 + 0.31 * hour.sin();
  let terrain = Terrain::new(&r.source);
  let view = View::new(w, h, terrain);
  let storm = lightning::Storm::new(&r.weather, terrain, &view, w, daylight);
  let aspect = w as f64 / h as f64;
  let sky_scale = (1. - 0.43 / view.height) / 0.57;
  let sun_y = (0.57 - 0.46 * (alt / 55.).tanh()) * sky_scale;
  let bow = 0.6 * r.droplets * smooth(alt / 5.) * smooth((32. - alt) / 14.) * smooth(direct / 0.5);
  let mut photo = None;
  let layer = art(&r.source)
    .map(|svg| illustration::load(svg, w, h, &view, path, r, terrain))
    .transpose()?;
  let rgba = layer.as_deref();
  let season = season::Season::new(terrain, &r.season_date)?;
  if !SCENES.contains(&r.source.as_str()) {
    let path = image(&r.source)?;
    let (width, height) =
      image_size(&path).ok_or_else(|| invalid("Cannot read daylight image."))?;
    size(width as u32, height as u32)?;
    let pix = Pixbuf::from_file_at_scale(path, w, h, true).map_err(io::Error::other)?;
    photo = Some(pix.apply_embedded_orientation().unwrap_or(pix));
  }
  let (w, h) = photo.as_ref().map_or((w, h), |p| (p.width(), p.height()));
  let photo_bytes = photo.as_ref().map(|p| p.read_pixel_bytes());
  let pixels = photo_bytes
    .as_deref()
    .zip(photo.as_ref())
    .map(|(bytes, p)| (bytes, p.rowstride() as usize, p.n_channels() as usize));
  let mut data = vec![0; (w * h * 3) as usize];
  let ridges: Vec<[f64; 5]> = (0..w)
    .map(|col| terrain.ridges(view.x(col as f64 / w as f64)))
    .collect();
  let gain = mix(
    mix([0.16, 0.22, 0.36], [0.37, 0.48, 0.69], lunar),
    [1.03, 1.02, 1.],
    daylight,
  );
  let gain = mix(gain, [1.04, 0.81, 0.66], gold);
  let shore = terrain.shore();
  let moonlight = lunar * night;
  let halo = moonlight::halo(cover);
  let earthshine = moonlight::earthshine(moon.fraction, night, direct);
  let surface_moon = alt <= 0. && moon_trail(terrain, 0.) > 0.;
  let clearance = if alt > 0. {
    disc_clearance(&ridges, &view, sun_x, sun_y, aspect)
  } else {
    0.
  };
  let reflection = if alt > 0. {
    smooth(alt / 7.) * direct * clearance
  } else if moonlight > 0. {
    let clear = disc_clearance(&ridges, &view, moon.x, moon.y * sky_scale, aspect);
    smooth(-alt / 7.) * moonlight * if surface_moon { clear } else { 0.08 + 0.92 * clear }
  } else {
    0.
  };
  let reflected_light = if alt > 0. {
    highlight
  } else {
    [200., 222., 251.]
  };
  let sample_radius = (0.005 * w as f64 / view.span).round().max(1.) as usize;
  // A ridge's exposure is shared by every row, including its reflection.
  let sunlight = if alt <= -5. && moonlight > 0. && photo.is_none() {
    sunlight::Sunlight::moonlit(&ridges, rgba, &view, &moon, moonlight * smooth((-alt - 5.) / 5.))
  } else {
    sunlight::Sunlight::new(&ridges, rgba, h as usize, &view, alt, hour, direct)
  };
  let snow_cover: Vec<[(f32, f32); 5]> = if snowy && photo.is_none() {
    (0..ridges.len())
      .map(|col| {
        let left = ridges[col.saturating_sub(sample_radius)];
        let right = ridges[(col + sample_radius).min(ridges.len() - 1)];
        std::array::from_fn(|k| {
          let rise = (right[k] - left[k]).abs();
          let amount = r
            .pack
            .map_or(1., |p| p.cover(ridges[col][k], sunlight.shade(col, k)));
          let x = view.x(col as f64 / w as f64) + 12.;
          let drift = 0.66 * texture(x * 92., k as f64) + 0.34 * texture(x * 381., k as f64);
          let cover = amount
            * (0.28 + 0.61 * drift)
            * (1. - 0.75 * smooth(rise / 0.055))
            * (1. - 0.105 * k as f64);
          (cover as f32, (1. / (0.005 + 0.034 * drift * amount)) as f32)
        })
      })
      .collect()
  } else {
    vec![]
  };
  let base = mix([8., 16., 34.], season.base(terrain.base()), daylight);
  let ambient = Ambient::at(r.time, r.ambient && photo.is_none());
  let aurora = terrain.aurora(alt, direct, lunar, r.time + ambient.aurora_ms, w);
  let width = w as usize;
  let rows = h as usize;
  let inversion = fog::inversion(r, terrain, alt, hour, direct);
  let bank_light = mix(air, horizon, 0.38);
  let valley = if inversion > 0. && photo.is_none() {
    fog::columns(&ridges, &view, shore, inversion)
  } else {
    vec![]
  };
  let mist = if r.mist > 0. && photo.is_none() {
    fog::columns(&ridges, &view, shore, r.mist)
  } else {
    vec![]
  };
  // Low mist pools toward the shore, above the nearest ridges. Its shape
  // is stable between the same slow ambient updates as the other mist.
  let fog_centers: Vec<_> = if weather.fog > 0. && photo.is_none() {
    ridges
      .iter()
      .enumerate()
      .map(|(col, heights)| {
        let x = col as f64 / w as f64 + ambient.mist;
        0.46 * shore.min(0.79)
          + 0.54 * heights[2].clamp(0.28, 0.72)
          + 0.11 * (texture(x * 6., 3.) - 0.5)
      })
      .collect()
  } else {
    vec![]
  };
  let side = hour.sin() * daylight * direct + (moon.x - 0.5) * moonlight;
  let shore_art = shore::Shore::new(terrain, &view, width, gain, daylight, side);
  let mut relief = relief::Relief::new(terrain, &season, gain, horizon, side, gold * direct);
  let tuscany =
    (terrain == Terrain::Tuscany).then(|| tuscany::Scene::new(&season, gain, horizon, side));
  let canyon =
    (terrain == Terrain::Canyon).then(|| canyon::Scene::new(gain, horizon, side, season.winter));
  let mut fuji = (terrain == Terrain::Fuji).then(|| {
    fuji::Scene::new(
      width,
      rows,
      &season,
      gain,
      horizon,
      gold * direct,
      side,
      daylight,
      r.pack.map_or(weather.settled, |p| p.sheltered),
    )
  });
  // Only the bright end of the snow palette catches the moon. The existing
  // gully and rock masks keep shaded snow blue, including in reflections.
  let silver = moonlight * smooth(moon.altitude / 25.) * smooth((-alt - 5.) / 5.);
  if silver > 0. {
    relief.silver_snow(silver);
    if let Some(scene) = &mut fuji {
      scene.silver_snow(silver);
    }
  }
  // Grade palette entries once: a linear color transform commutes with
  // interpolation across a face, including the reflected landscape.
  let grade_faces =
    CLEARING && canyon.is_none() && tuscany.is_none() && rgba.is_none() && pixels.is_none();
  if grade_faces {
    relief.grade(cover);
    if let Some(scene) = &mut fuji {
      scene.grade(cover);
    }
  }
  // Compute visibility before shading so ray sampling is independent of
  // the order in which worker threads paint the rows.
  let mut sky = Vec::new();
  let mut exposed = 0.;
  let mut disc = 0.;
  if pillars && alt > 0. {
    let bytes = rgba.unwrap();
    let skyline: Vec<_> = ridges
      .iter()
      .map(|r| r.iter().copied().fold(1., f64::min))
      .collect();
    sky.resize(width * rows, 0u8);
    for (row, line) in sky.chunks_exact_mut(width).enumerate() {
      let y = row as f64 / h as f64;
      let scene_y = view.y(y);
      for (col, visibility) in line.iter_mut().enumerate() {
        let x = col as f64 / w as f64;
        if scene_y < skyline[col] {
          let alpha = bytes[(row * width + col) * 4 + 3];
          *visibility = ((1. - pillar_coverage(alpha)) * 255.) as u8;
        }
        if (y - sun_y).abs() < 0.043 {
          let d = ((x - sun_x) * aspect).powi(2) + (y - sun_y).powi(2);
          let weight = smooth((0.0018 - d) / 0.0002);
          exposed += weight * *visibility as f64 / 255.;
          disc += weight;
        }
      }
    }
  }
  let visibility = if pillars && disc > 0. {
    exposed / disc
  } else {
    clearance
  };
  let pillar = sun_pillar(r, alt, direct) * visibility;
  let ray_columns: Vec<_> = if exposed > 0. {
    (0..width).map(|col| ray_axis(col, width, sun_x)).collect()
  } else {
    vec![]
  };
  let transmission: [f64; 256] = std::array::from_fn(|a| a as f64 / 255.);
  // Shade broad areas of moonlit sky in short spans, including thin cloud.
  // Aurora ribbons, precipitation and fog still need individual columns.
  // Retain full resolution around the disc, stars and foreground artwork.
  let moon_sky = moonlight > 0. && alt <= -5. && weather.fog == 0.
    && weather.rain == 0. && !weather.snow && aurora.is_empty();
  let dry_sky = cover == 0. && weather.fog == 0. && weather.rain == 0.
    && !weather.snow && aurora.is_empty() && pillar == 0. && bow == 0. && storm.is_none();
  let sky_top: Vec<_> = if ((CLEARING || moon_sky) && rgba.is_none() || dry_sky) && pixels.is_none() {
    ridges
      .iter()
      .map(|r| r.iter().copied().fold(1., f64::min))
      .collect()
  } else {
    vec![]
  };
  // Reflect the completed land and sky in place. With precipitation or fog
  // the last pass includes effects between the camera and the landscape;
  // in that case shade the reflected rows directly. Fuji has a near branch
  // and the SVGs have foregrounds which must also stay out of the water.
  let mirror =
    shore < 1. && pixels.is_none() && rgba.is_none() && fuji.is_none() && !surface_weather;
  let bank = if mirror {
    (0..rows)
      .find(|&row| view.y(row as f64 / h as f64) > shore)
      .unwrap_or(rows)
  } else {
    rows
  };
  let columns: Vec<_> = (0..width)
    .map(|col| {
      let x = col as f64 / width as f64;
      Column {
        x,
        moon_dx: (x - moon.x) * aspect / 0.041,
        star: (x * 1600. * view.span) as u32,
      }
    })
    .collect();
  // Each shadow tap projects independently along the two image axes.
  let project = |p: f64, target: f64, size: usize| {
    [0.015, 0.03, 0.045, 0.06].map(|t| ((p + (target - p) * t) * size as f64) as usize)
  };
  let shadow_columns: Vec<_> = if rgba.is_some() && moonlight > 0. {
    columns.iter().map(|column| project(column.x, moon.x, width)).collect()
  } else {
    vec![]
  };
  let paint_rows = |start_row: usize, chunk: &mut [u8], reflected: &[u8]| {
    for (local, line) in chunk.chunks_exact_mut(width * 3).enumerate() {
      let row = start_row + local;
      let y = row as f64 / h as f64;
      let scene_y = view.y(y);
      let water = scene_y > shore;
      let mist_y = scene_y - shore.min(0.75);
      // The two overlapping layers use the same vertical profile across a row.
      let low_mist = !mist.is_empty() && (-0.17..0.03).contains(&mist_y);
      let (upper, lower) = if low_mist {
        (
          smooth(1. - (mist_y + 0.09).abs() / 0.08),
          smooth(1. - (mist_y + 0.05).abs() / 0.08),
        )
      } else {
        (0., 0.)
      };
      let damp = 0.22 * r.damp * smooth((y - 0.29) / 0.57);
      let (depth, phase, ripple) = water_row(scene_y, shore);
      let edge = smooth(depth / 0.055);
      let tint = terrain.water_tint(top, gain, depth);
      let opacity = edge * (0.21 + 0.16 * depth + ripple * 3.).clamp(0., 0.55);
      let mut waves = texture_line(if water {
        phase + ambient.water * 680.
      } else {
        (y + ambient.water) * 680.
      });
      let frequency = 106. - 48. * depth;
      let terrain_v = if water {
        2. * shore - scene_y + ripple
      } else {
        scene_y
      };
      let v = if water {
        1. - (1. - terrain_v) / view.height
      } else {
        y
      };
      // A shallow, almost level cloud top behind the two nearest ridges.
      let band = !valley.is_empty() && (0.36..0.58).contains(&terrain_v);
      let layer = |top| smooth((terrain_v - top) / 0.045) * smooth((0.58 - terrain_v) / 0.12);
      let bank_weights = if band {
        (layer(0.36), layer(0.405))
      } else {
        (0., 0.)
      };
      let sky_y = v / (0.63 * sky_scale);
      let background = mix(top, horizon, smooth(sky_y));
      let glint_scale = if alt > 0. {
        1.
      } else if surface_moon {
        aspect / moon_trail(terrain, depth)
      } else {
        aspect / (0.68 + 0.94 * smooth(depth))
      };
      let intensity = reflection * edge;
      let moon_glint = |lake, x: f64, wave: f64| {
        if intensity == 0. {
          return lake;
        }
        let dx = (x - light_x) * glint_scale;
        let crest = smooth((wave - 0.32) / 0.56);
        let silver = (0.12 + 0.84 * crest) / (1. + 220. * dx * dx);
        mix(lake, reflected_light, intensity * silver)
      };
      let mut water_line = terrain.water_line(scene_y, ripple, gain);
      let mut season_line = season.water_line(scene_y, gain);
      let mut lake_color = |c, col, x, wave: f64| {
        let mut lake = mix(c, tint, opacity);
        if !surface_moon {
          lake = glint(lake, reflected_light, x - light_x, wave, intensity, glint_scale);
        }
        let lake = water_line(lake, view.x(x), aurora.get(col));
        // Surface highlights sit above the reef tint, but below seasonal ice.
        let lake = if surface_moon { moon_glint(lake, x, wave) } else { lake };
        season_line(lake, x)
      };
      if !reflected.is_empty() {
        let scale = h as f64 / view.height;
        let center = h as f64 - (1. - terrain_v) * scale;
        let amplitude = (0.004 + 0.038 * depth) * scale;
        let sample = |x: f64| {
          let wave = waves((x + 1.) * frequency);
          ((center + (wave - 0.5) * amplitude + 0.5) as usize, wave)
        };
        if surface_moon && terrain == Terrain::Alpine && !season.changes_water() {
          mirror_line(line, reflected, &columns, sample, |c, _, x, wave| {
            moon_glint(mix(c, tint, opacity), x, wave)
          });
        } else {
          mirror_line(line, reflected, &columns, sample, lake_color);
        }
        continue;
      }
      let background = mix(
        background,
        [133., 110., 183.],
        blue * 0.56 * smooth(1. - (sky_y - 0.51).abs() / 0.46),
      );
      let blush = (0.25 * gold * direct + 0.36 * blue) * smooth(sky_y);
      let mut clouds = cloud_line(v, ambient.clouds, view.span, width, fuji.is_some());
      let mut veil = texture_line(v * 11.);
      let mut billows = texture_line(v * 45.);
      let mut dispersing = clouds::sample(v, view.span, ambient.clouds, width, cover, air);
      let sky_span = !sky_top.is_empty() && !water && !low_mist;
      let sun_row = (v - sun_y).abs() < 0.045;
      let moon_row = moon.visible * night > 0. && (v - moon.y * sky_scale).abs() < 0.055;
      let star_row = (1600. * view.span).ceil() as u32 * (v * 900.) as u32;
      let moon_dy = (v - moon.y * sky_scale) / 0.041;
      let bow_y = 0.57 * sky_scale + alt * 0.011 - v;
      let rise = sun_y - v;
      let shaft = pillar * smooth(rise / 0.05) * smooth(1. - rise / 0.26);
      let sky_light = |c, x: f64| {
        if shaft > 0. {
          let dx = ((x - sun_x) * aspect).abs();
          let glow = 0.7 * smooth(1. - dx / 0.025) + 0.3 * smooth(1. - dx / 0.065);
          mix(c, [255., 211., 145.], shaft * glow)
        } else {
          rainbow(c, (x - (1. - sun_x)) * aspect, bow_y, bow)
        }
      };
      let mut wisps = cloud_line(v, ambient.clouds, view.span, width, true);
      let mut fast_sky = clouds::sky(width, view.span, daylight, |i| {
        let x = i as f64 / w as f64;
        let mut c = background;
        if blush > 0. {
          c = mix(
            c,
            [255., 166., 117.],
            blush / (1. + 13. * (x - sun_x).powi(2)),
          );
        }
        if !CLEARING && !weather.clear && v < 0.63 * sky_scale {
          let cloud = wisps(i, x * view.span + ambient.clouds);
          let veil = smooth((cloud - 0.48) / 0.36) * smooth(v / 0.24) * cloud_fade;
          c = mix(c, highlight, veil * (0.03 + moonlight * 0.08 + daylight * 0.48 + gold * 0.23));
        }
        if let Some(bands) = aurora.get(i.min(width - 1)) {
          c = bands.light(c, v);
        }
        if alt > -5. {
          let d = ((x - sun_x) * aspect).powi(2) + (v - sun_y).powi(2);
          c = mix(
            c,
            [255., 246., 206.],
            smooth((alt + 5.) / 12.) * 0.55 / (1. + 180. * d),
          );
        }
        if moonlight > 0. {
          let d =
            ((x - moon.x) * aspect / 0.041).powi(2) + ((v - moon.y * sky_scale) / 0.041).powi(2);
          c = mix(
            c,
            [214., 232., 255.],
            moonlight * moonlight::glow(d, halo),
          );
        }
        if CLEARING || cover > 0. {
          let (mut cloud, opacity) = dispersing(i, c);
          if moonlight > 0. {
            let d = ((x - moon.x) * aspect / 0.041).powi(2) + moon_dy * moon_dy;
            cloud = moonlight::cloud_edge(cloud, opacity, d, moonlight);
          }
          clouds::grade(sky_light(cloud, x), cover)
        } else {
          c
        }
      });
      let mut weather_row = weather.row(y, air, ice);
      let lightning = storm.as_ref().map(|s| s.row(terrain_v, water));
      let mut mountain = fuji.as_ref().map(|scene| scene.row(terrain_v));
      let mut fields = tuscany.as_ref().map(|scene| scene.row(terrain_v));
      let mut mesas = canyon.as_ref().map(|scene| {
        let mut rocks = scene.row(terrain_v);
        let tree = scene.tree(terrain_v);
        let mut scan = relief::scanline(&view, &ridges, move |x, k, d, _| rocks(x, k, d));
        move |col, x, k| tree(x).unwrap_or_else(|| scan(col, k, terrain_v))
      });
      let mut landscape = relief::scanline(&view, &ridges, relief.row(terrain_v));
      let snow_light = if fuji.is_some() {
        0.
      } else {
        relief.snow(terrain_v)
      };
      let mut samples = illustration::samples(terrain, y, h, &view);
      let mut mist_line = texture_line(scene_y * 34.);
      let art_y = scene_y.max(0.);
      let art_shade = 0.16 * smooth((art_y - 0.78) / 0.22);
      let haze = if terrain == Terrain::Seychelles { 0.14 } else { 0.26 };
      let art_haze = haze * smooth((0.92 - art_y) / 0.67);
      let mist_band = if falls {
        smooth((art_y - 0.55) / 0.28) * smooth((0.96 - art_y) / 0.15)
      } else {
        smooth((art_y - 0.25) / 0.39) * smooth((0.86 - art_y) / 0.25)
      };
      let art_mist = mist_band * if pillars || falls { 0.33 } else { 0.09 };
      let mut rock = texture_line(art_y * 54.);
      let shadow_rows = project(y, moon.y, rows).map(|sy| width * (4 * rows + sy));
      let branch = fuji.as_ref().map(|scene| scene.branch(row));
      let rays = exposed > 0. && y > sun_y + 0.043;
      let ray_rows = if rays {
        ray_axis(row, rows, sun_y).map(|sy| sy * width)
      } else {
        [0; 32]
      };
      for (col, (out, column)) in line.chunks_exact_mut(3).zip(&columns).enumerate() {
        let i = row * w as usize + col;
        let x = column.x;
        let mut ground = pixels.is_some();
        let mut color = if let Some(ink) = branch.as_ref().and_then(|sample| sample(col)) {
          ground = true;
          ink
        } else if rgba.is_none() && sky_span
          && scene_y < sky_top[col]
          && (!sun_row || ((x - sun_x) * aspect).abs() > 0.045)
          && (!moon_row || ((x - moon.x) * aspect).abs() > 0.055)
          && (night == 0. || noise(column.star + star_row) <= 0.9988)
          && shore_art
            .as_ref()
            .and_then(|art| art.sample(col, scene_y))
            .is_none()
        {
          let color = fast_sky(col);
          let grain = grain(row, col, i, fuji.is_some());
          for (dst, channel) in out.iter_mut().zip(color) {
            *dst = (channel + grain) as u8;
          }
          continue;
        } else if let Some((bytes, stride, channels)) = &pixels {
          let offset = row * stride + col * channels;
          std::array::from_fn(|k| bytes[offset + k] as f64 * gain[k])
        } else {
          let offset = i * 4;
          let opaque =
            rgba.is_some_and(|bytes| bytes[offset + 3] >= if pillars { 112 } else { 255 });
          let heights = &ridges[col];
          let wave = if water && !opaque {
            waves((x + 1.) * frequency)
          } else {
            0.
          };
          let surface = if water {
            terrain_v + (wave - 0.5) * (0.004 + 0.038 * depth)
          } else {
            terrain_v
          };
          // Opaque artwork supplies its own ground mask below.
          let ridge = if opaque { None } else { heights.iter().rposition(|height| surface >= *height) };
          ground = !water && ridge.is_some();
          let mut c = background;
          if !opaque {
            // Illustrated cliffs still need the alpha and mist passes below.
            if ridge.is_none() && sky_span && dry_sky
              && (!sun_row || ((x - sun_x) * aspect).abs() > 0.045)
              && (!moon_row || ((x - moon.x) * aspect).abs() > 0.055)
              && (night == 0. || noise(column.star + star_row) <= 0.9988)
            {
              c = fast_sky(col);
            } else if ridge.is_none() {
              let cloud_x = x * view.span + ambient.clouds;
              if blush > 0. {
                c = mix(
                  c,
                  [255., 166., 117.],
                  blush / (1. + 13. * (x - sun_x).powi(2)),
                );
              }
              if !CLEARING && v < 0.63 * sky_scale && !weather.clear {
                let clouds = clouds(col, cloud_x);
                let veil = smooth((clouds - 0.48) / 0.36) * smooth(v / 0.24) * cloud_fade;
                c = mix(
                  c,
                  highlight,
                  veil * (0.03 + lunar * night * 0.08 + daylight * 0.48 + gold * 0.23),
                );
              }
              if let Some(bands) = aurora.get(col) {
                c = bands.light(c, v);
              }
              if night > 0. {
                let star = noise(column.star + star_row);
                if star > 0.9988 {
                  c = mix(
                    c,
                    [255.; 3],
                    night * moonlight::star(column.moon_dx, moon_dy, moon.visible, lunar)
                      * smooth((star - 0.9988) / 0.0012),
                  );
                }
              }
              if alt > -5. {
                let d = ((x - sun_x) * aspect).powi(2) + (v - sun_y).powi(2);
                c = mix(
                  c,
                  [255., 246., 206.],
                  smooth((alt + 5.) / 12.)
                    * (0.55 / (1. + 180. * d) + 0.45 * smooth((0.0018 - d) / 0.0002)),
                );
              }
              if moon.visible * night > 0. {
                let dx = column.moon_dx;
                let dy = moon_dy;
                let d = dx * dx + dy * dy;
                let light = [214., 232., 255.];
                c = mix(
                  c,
                  light,
                  moonlight * moonlight::glow(d, halo),
                );
                if d < 1. {
                  let [a, b, z] = moon.direction;
                  let lit = smooth(0.5 + 18. * (dx * a + dy * b + (1. - d).sqrt() * z));
                  let albedo = moonlight::surface(dx, dy, moon.rotation);
                  c = mix(
                    c,
                    light.map(|v| v * albedo),
                    (lit + (1. - lit) * earthshine)
                      * moon.visible
                      * night
                      * smooth((1. - d) * 10.)
                      * smooth(moon.fraction * 100.),
                  );
                }
              }
              if cover > 0. {
                let cloud = 0.68 * veil(cloud_x * 5.) + 0.32 * billows(cloud_x * 20.);
                let opacity = smooth((cloud + cover - 0.73) / 0.54) * cloud_fade;
                c = mix(c, air.map(|k| k * (0.69 + cloud * 0.47)), opacity);
                if moonlight > 0. {
                  let distance_sq = column.moon_dx * column.moon_dx + moon_dy * moon_dy;
                  c = moonlight::cloud_edge(c, opacity, distance_sq, moonlight);
                }
              }
              c = sky_light(c, x);
              if let Some(light) = &lightning {
                c = light(c, col);
              }
            }
            // Even the illustrated foregrounds sit in the same layered atmosphere.
            if let Some(k) = ridge {
              let depth = surface - heights[k];
              let world_x = view.x(x);
              c = if let Some(shade) = &mut mountain {
                shade(world_x, k, depth, surface)
              } else if let Some(shade) = &mut fields {
                shade(world_x, k, depth)
              } else if let Some(shade) = &mut mesas {
                shade(col, world_x, k)
              } else {
                let color = landscape(col, k, surface);
                terrain.mist(color, k, world_x, surface, gain, ambient.mist)
              };
              if k > 0 || terrain != Terrain::Fuji {
                if fields.is_none() && mesas.is_none() {
                  c = sunlight.light(c, col, k, depth, snow_light);
                }
                if snowy && depth < 0.039 {
                  let (cover, falloff) = snow_cover[col][k];
                  c = mix(
                    c,
                    ice,
                    f64::from(cover) * smooth(1. - depth * f64::from(falloff)),
                  );
                }
              }
              if ground && damp > 0. {
                c = c.map(|value| value * (1. - damp));
              }
              if band && k < 3 {
                let (high, low) = valley[col];
                let density = high * bank_weights.0 + low * bank_weights.1;
                c = mix(c, bank_light, density * [1.65, 1.25, 0.65][k]);
              }
            }
            if let Some(ink) = shore_art.as_ref().and_then(|art| art.sample(col, surface)) {
              c = ink;
              ground = !water;
            }
            if water {
              c = lake_color(c, col, x, wave);
            }
          }
          if let Some(bytes) = rgba {
            let mut foreground = std::array::from_fn(|k| bytes[offset + k] as f64 * gain[k]);
            if bytes[offset + 3] != 0 {
              let y = scene_y.max(0.);
              let u = view.x(x) + 12.;
              let [red, blue] = [bytes[offset], bytes[offset + 2]];
              let pool = falls && blue > 115 && y >= 0.84;
              if bytes[offset + 3] >= 96 {
                ground = !pool && !(falls && red > 145 && blue > 160);
              }
              let detail = if pool {
                texture(u * 62., y * 630.) - 0.5
              } else if falls && red > 145 && blue > 160 {
                texture(u * 620., y * 9.) - 0.65
              } else if dunes {
                texture(u * 48., y * 420. + u * 32.) - 0.5
              } else if pillars {
                rock(u * 410.) - 0.5
              } else {
                0.
              };
              let shade = 0.965 - if ground { damp } else { 0. } + detail * 0.085
                - art_shade;
              foreground = foreground.map(|channel| channel * shade);
              if !pool {
                foreground = sunlight.foreground(foreground, col, y);
              }
              foreground = mix(foreground, base, if dunes { 0.11 } else { 0.08 });
              let green = bytes[offset + 1];
              if !r.season_date.is_empty() && green > red && green > blue && red < 100 {
                foreground = season.foliage(foreground, 0.66, green as f64 / 200., gain);
              }
              foreground = mix(foreground, horizon, art_haze);
              if pool {
                foreground = glint(
                  mix(foreground, top, 0.32),
                  reflected_light,
                  x - light_x,
                  waves((x - light_x + 1.) * 85.),
                  0.45 * reflection,
                  glint_scale,
                );
              }
              if weather.settled > 0. && row > 0 && ground {
                let sample_row = samples(x);
                let above = sample_row.saturating_sub((h / 100) as usize);
                let exposed = 1. - bytes[width * rows * 4 + above * width + col] as f64 / 255.;
                foreground = mix(foreground, ice, 0.75 * weather.settled * exposed);
              }
              if art_mist > 0. {
                foreground = mix(foreground, horizon, art_mist * mist_line((u + ambient.mist) * 8.));
              }
            }
            let alpha = bytes[offset + 3];
            let mut coverage = alpha as f64 / 255.;
            if pillars {
              coverage = pillar_coverage(alpha);
              if coverage > 0. {
                let haze = mix(top, horizon, smooth(y / 0.63));
                foreground = mix(haze, foreground, alpha as f64 / (255. * coverage));
              }
            }
            c = if opaque { foreground } else { mix(c, foreground, coverage) };
            // Project nearby silhouettes into the mist toward the viewer.
            if !shadow_columns.is_empty() && y > moon.y && coverage < 1. {
              let mut shadow = 0.;
              for (start, sx) in shadow_rows.into_iter().zip(shadow_columns[col]) {
                let alpha = bytes[start + sx];
                shadow += alpha.saturating_sub(bytes[offset + 3]) as f64 / 1020.;
              }
              c = c.map(|channel| channel * (1. - 0.35 * shadow * lunar * night));
            }
            // Integrate sky visibility towards the moving sun through the mist.
            // Opaque foreground cliffs occlude both the glow and the shafts.
            // Below the disc we know how much sunlight clears the skyline.
            // Fade the rays continuously as a peak crosses the sun.
            if rays && coverage < 1. && ((x - sun_x) * aspect).abs() < 1.15 {
              let mut sum = 0.;
              for (&start, &sx) in ray_rows.iter().zip(&ray_columns[col]) {
                sum += transmission[sky[start + sx] as usize];
              }
              let distance = ((x - sun_x) * aspect).hypot(y - sun_y);
              let angle = ((x - sun_x) * aspect).atan2(y - sun_y);
              let shafts = 0.55 + 0.3 * (17. * angle).cos() + 0.15 * (39. * angle).sin();
              let beam = smooth(alt / 9.)
                * (exposed / disc)
                * shafts
                * direct
                * smooth((y - sun_y - 0.043) / 0.12)
                * (1. - smooth(distance / 1.15))
                * (1. - smooth(coverage));
              c = mix(c, [255., 235. - gold * 39., 174.], beam * sum / 37.);
            }
          }
          c
        };
        if low_mist {
          let (high, low) = mist[col];
          color = mix(color, air, high * upper + low * lower);
        }
        if CLEARING && !(grade_faces && (ground || water)) {
          color = clouds::grade(color, cover);
        } else if surface_weather {
          let bank = fog_centers
            .get(col)
            .map_or(0.5, |center| smooth(1. - (scene_y - center).abs() / 0.23));
          color = weather_row(color, x, ground, bank);
        }
        let grain = grain(row, col, i, fuji.is_some() || pixels.is_some());
        for (dst, channel) in out.iter_mut().zip(color.iter_mut()) {
          *dst = (*channel + grain) as u8;
        }
      }
    }
  };
  let (land, water) = data.split_at_mut(bank * width * 3);
  render_rows(land, width * 3, |start, chunk| {
    paint_rows(start, chunk, &[])
  });
  if !water.is_empty() {
    render_rows(water, width * 3, |start, chunk| {
      paint_rows(start + bank, chunk, land)
    });
  }
  drop(fuji);
  drop(shore_art);
  drop(layer);
  drop(sky);
  drop(sunlight);
  drop(columns);
  drop(ridges);
  let tmp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
  let mut encoder = png::Encoder::new(tmp.as_file(), w as u32, h as u32);
  encoder.set_color(png::ColorType::Rgb);
  encoder.set_filter(png::FilterType::Sub);
  encoder.set_compression(png::Compression::Fast);
  let mut writer = encoder.write_header()?;
  writer.write_image_data(&data)?;
  writer.finish()?;
  tmp.persist(path)?;
  Ok(alt)
}

// Ordered dither keeps gradients free of bands and compresses well.
fn grain(row: usize, col: usize, i: usize, random: bool) -> f64 {
  if random {
    (noise(i as u32) - 0.5) * 2.
  } else {
    const DITHER: [u8; 16] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    DITHER[(row & 3) * 4 + (col & 3)] as f64 / 16. - 0.46875
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn reef_and_ice_samples_are_independent_of_scan_order() {
    let winter = season::Season::new(Terrain::Alpine, "2026-01-15").unwrap();
    let gain = [0.4, 0.5, 0.7];
    let lake = [18., 31., 72.];
    for y in [0.71, 0.86, 0.98] {
      let mut reef = Terrain::Lagoon.water_line(y, 0., gain);
      let mut ice = winter.water_line(y, gain);
      for x in [0., 0.01, 0.015, 0.7, 0.99, 0.01] {
        assert_eq!(reef(lake, x, None), Terrain::Lagoon.water_line(y, 0., gain)(lake, x, None));
        assert_eq!(ice(lake, x), winter.water_line(y, gain)(lake, x));
      }
    }
  }

  #[test]
  fn moon_trails_widen_toward_the_viewer() {
    for terrain in SCENES.map(Terrain::new) {
      if terrain.shore() == 1. || terrain == Terrain::Iceland {
        assert_eq!(moon_trail(terrain, 0.5), 0.);
        continue;
      }
      assert!(moon_trail(terrain, 0.) > 0.);
      assert!(moon_trail(terrain, 1.) > moon_trail(terrain, 0.));
    }
    assert!(moon_trail(Terrain::Lagoon, 0.5) > moon_trail(Terrain::Alpine, 0.5));
    assert!(moon_trail(Terrain::Lofoten, 0.9) > moon_trail(Terrain::Fuji, 0.9));
  }

  #[test]
  fn ridge_eclipses_moon_reflection_gradually() {
    let view = View::new(160, 90, Terrain::Alpine);
    let at = |y| disc_clearance(&[[0.4; 5]; 160], &view, 0.5, y, 16. / 9.);
    assert_eq!(at(0.3), 1.);
    assert!((at(0.4) - 0.5).abs() < 1e-8);
    assert_eq!(at(0.5), 0.);
  }
  #[test]
  fn twilight_peaks_below_the_horizon() {
    assert_eq!(twilight(-13.), 0.);
    assert_eq!(twilight(-5.), 1.);
    assert!(twilight(0.) > 0. && twilight(0.) < 1.);
    assert_eq!(twilight(6.), 0.);
  }
  #[test]
  fn scanline_reuses_noise_without_changing_interpolation() {
    for y in [-0.2, 0., 0.98, 1., 44.53] {
      let mut line = texture_line(y);
      for col in -10..1024 {
        let x = col as f64 / 31.;
        assert_eq!(line(x), texture(x, y));
      }
    }
  }

  #[test]
  fn clouds_stay_close_to_the_full_sample_across_sky_gaps() {
    for (width, span) in [(1920, 1.), (3840, 1.), (5120, 2.)] {
      for v in [0.1, 0.3, 0.52] {
        let mut full = cloud_line(v, 0.04, span, width, true);
        let mut sampled = cloud_line(v, 0.04, span, width, false);
        for col in (0..width).filter(|i| i % 85 < 54) {
          let x = col as f64 / width as f64 * span + 0.04;
          assert!((full(col, x) - sampled(col, x)).abs() < 0.003);
        }
      }
    }
  }

  #[test]
  fn fishing_village_and_reflection_survive_a_portrait_crop() {
    let request: Request = serde_json::from_value(json!({
      "time":1782043200000_i64,"latitude":45,"longitude":0,
      "source":"scene:lofoten","preview":true
    }))
    .unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("reine.png");
    for (w, h) in [(640, 360), (360, 640), (1024, 288)] {
      paint(&request, &path, w, h).unwrap();
      let view = View::new(w, h, Terrain::Lofoten);
      let image = Pixbuf::from_file(&path).unwrap();
      let bytes = image.read_pixel_bytes();
      let mut red = [0; 2];
      for row in 0..h {
        let y = view.y(row as f64 / h as f64);
        if (y - 0.69).abs() > 0.075 {
          continue;
        }
        for col in 0..w {
          let i = (image.rowstride() * row + col * image.n_channels()) as usize;
          if bytes[i] > bytes[i + 1].saturating_add(42) {
            red[usize::from(y > 0.69)] += 1;
          }
        }
      }
      assert!(red[0] > 50 && red[1] > 50, "{w}×{h}: {red:?}");
    }
  }

  #[test]
  fn bands_include_the_partial_last_row_group() {
    let stride = 1024 * 3;
    let mut data = vec![0; stride * 371];
    render_rows(&mut data, stride, |start, bytes| {
      for (row, line) in bytes.chunks_exact_mut(stride).enumerate() {
        line.fill((start + row + 1) as u8);
      }
    });
    for (row, line) in data.chunks_exact(stride).enumerate() {
      assert!(line.iter().all(|&v| v == (row + 1) as u8));
    }
  }

  #[test]
  fn distant_pillars_block_direct_light_but_leave_gaps_open() {
    let layer = landscape(
      art("scene:zhangjiajie").unwrap(),
      1600,
      900,
      &View::new(1600, 900, Terrain::Pillars),
    )
    .unwrap();
    let pixels = layer.read_pixel_bytes();
    let alpha = |x: usize| pixels[380 * layer.rowstride() as usize + x * 4 + 3];
    assert!(alpha(830) < 255);
    assert_eq!(pillar_coverage(alpha(830)), 1.);
    assert_eq!(pillar_coverage(alpha(690)), 0.);
    assert_eq!(pillar_coverage(56), 0.5);
  }
  #[test]
  fn terrain_catalog_and_aurora_visibility() {
    for id in SCENES.into_iter().skip(1) {
      assert!(Terrain::new(id) != Terrain::Alpine, "{id}");
    }
    let lights = |alt, direct| Terrain::Lofoten.aurora(alt, direct, 0., 1718971200000, 320);
    assert!(lights(4., 1.).is_empty());
    assert!(lights(-20., 0.).is_empty());
    assert_eq!(lights(-20., 1.).len(), 320);
    assert!(Terrain::Fuji
      .aurora(-20., 1., 0., 1718971200000, 320)
      .is_empty());
  }
  #[test]
  fn collections_respect_filters_and_skip_current() {
    for &(name, members) in COLLECTIONS {
      let mut state = Library {
        mode: "daylight".into(),
        midnight_rotation: true,
        landscape_collection: name.into(),
        ..Default::default()
      };
      assert!(members.iter().all(|id| SCENES.contains(id)));
      assert!(validate_pool(&state).is_ok());
      if members.len() > 2 {
        state
          .landscape_choices
          .insert(members[0].into(), "exclude".into());
      }
      for day in 1..=8 {
        state.landscape_shuffle = day > 4;
        let last = state.rules.get("daylight").cloned().unwrap_or_default();
        advance(&mut state, format!("2026-01-{day:02}"), "");
        let next = state.rules.get("daylight").map_or("", String::as_str);
        assert!(members.contains(&next));
        assert!(!state.landscape_choices.contains_key(next));
        assert_ne!(last, next);
      }
    }
  }

  #[test]
  fn weather_weights_keep_other_choices_and_never_restore_filtered_scenes() {
    for (icon, id) in [
      ("moon", "scene:anse"),
      ("sun", "scene:tuscany"),
      ("cloud-fog", "scene:milford"),
      ("cloud-snow", ""),
      ("cloud-rain", "scene:iguazu"),
      ("cloud-drizzle", "scene:arashiyama"),
      ("cloud-lightning", "scene:geiranger"),
      ("cloud-moon", "scene:lofoten"),
    ] {
      assert!(SCENES.contains(&id));
      let mut choices = vec![id, "scene:algonquin"];
      weight_weather(&mut choices, icon);
      assert_eq!(choices, [id, "scene:algonquin", id, id]);
    }
    for icon in ["", "unknown", "cloud-snow"] {
      let mut choices = vec!["scene:anse", "scene:milford"];
      weight_weather(&mut choices, icon);
      assert_eq!(choices, ["scene:anse", "scene:milford"]);
    }
  }

  #[test]
  fn landscape_filters_and_shuffle_skip_the_current_scene() {
    let mut state = Library {
      mode: "daylight".into(),
      midnight_rotation: true,
      ..Default::default()
    };
    state
      .landscape_choices
      .insert(SCENES[1].into(), "exclude".into());
    state.landscape_weather = true;
    advance(&mut state, "2026-01-01".into(), "cloud-rain");
    assert_eq!(state.rules["daylight"], SCENES[2]);
    state.landscape_favorites_only = true;
    state.landscape_choices.insert("".into(), "favorite".into());
    assert!(validate_pool(&state).is_err());
    state
      .landscape_choices
      .insert(SCENES[3].into(), "favorite".into());
    validate_pool(&state).unwrap();
    state.landscape_shuffle = true;
    for day in 2..25 {
      let before = state.rules.get("daylight").cloned();
      advance(&mut state, format!("2026-01-{day:02}"), "cloud-snow");
      let after = state.rules.get("daylight").cloned();
      assert_ne!(before, after);
      assert!(after.is_none() || after.as_deref() == Some(SCENES[3]));
    }
  }

  #[test]
  fn midnight_rotation_is_once_per_local_date() {
    let mut state = Library {
      mode: "daylight".into(),
      daylight_date: "2026-12-31".into(),
      ..Default::default()
    };
    advance(&mut state, "2027-01-01".into(), "");
    assert!(state.rules.is_empty());
    state.midnight_rotation = true;
    advance(&mut state, "2026-12-31".into(), "");
    assert!(state.rules.is_empty());
    for (i, expected) in SCENES.iter().cycle().skip(1).take(SCENES.len()).enumerate() {
      let day = format!("2027-01-{:02}", i + 3);
      advance(&mut state, day.clone(), "");
      let mut restored: Library = serde_json::from_value(json!(state)).unwrap();
      advance(&mut restored, day, "");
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
      "scene:arashiyama",
    ] {
      let p = landscape(
        art(id).unwrap(),
        640,
        360,
        &View::new(640, 360, Terrain::new(id)),
      )
      .unwrap();
      let bytes = p.read_pixel_bytes();
      assert_eq!(bytes[320 * 4 + 3], 0);
      assert_eq!(bytes[359 * p.rowstride() as usize + 320 * 4 + 3], 255);
    }
  }
  #[test]
  fn ripples_start_at_the_shore_and_stay_below_it() {
    for id in SCENES {
      let shore = Terrain::new(id).shore();
      assert_eq!(water_row(shore, shore), (0., 0., 0.));
      let mut previous = 0.;
      for i in 1..=100 {
        let y = shore + (1. - shore) * i as f64 / 100.;
        let (_, phase, ripple) = water_row(y, shore);
        assert!(phase >= previous && ripple.abs() <= (y - shore) * 0.17);
        previous = phase;
      }
    }
  }

  #[test]
  fn reflections_fade_at_horizon_and_away_from_light() {
    let brightness = |dx, alt| {
      (800..900)
        .map(|y| glint([0.; 3], [1.; 3], dx, y as f64 / 1000., alt, 1.)[0])
        .sum::<f64>()
    };
    assert_eq!(brightness(0., 0.), 0.);
    assert!(brightness(0., 1.) > brightness(0.6, 1.));
  }

  #[test]
  fn april_2024_lunar_phases_and_local_horizon() {
    let at = |date: &str, lon| {
      moon(
        DateTime::parse_from_rfc3339(date)
          .unwrap()
          .timestamp_millis(),
        0.,
        lon,
      )
    };
    assert!(at("2024-04-08T18:21:00Z", 0.).fraction < 0.001);
    assert!((at("2024-04-15T19:13:00Z", 0.).fraction - 0.5).abs() < 0.02);
    let full = at("2024-04-23T23:49:00Z", 0.);
    assert!(full.fraction > 0.997 && full.visible == 1.);
    assert_eq!(at("2024-04-23T23:49:00Z", 180.).visible, 0.);
    assert!(at("2024-04-23T19:00:00Z", 0.).x < full.x);
  }

  #[test]
  fn fog_pools_and_snow_settles_only_on_land() {
    let render = |icon, land, bank| {
      Weather::from_icon(icon).row(0.95, [160.; 3], [245.; 3])([40.; 3], 0.5, land, bank)[0]
    };
    assert!(render("cloud-fog", false, 1.) > render("cloud-fog", false, 0.));
    assert!(render("cloud-snow", true, 0.) > render("cloud-snow", false, 0.));
  }

  #[test]
  fn ice_pillars_require_fresh_cold_humid_low_sun() {
    let mut r: Request = serde_json::from_value(json!({
      "time":10000000,"scheduled":true,"preview":false,"source":"",
      "weather":"sun","observation":[10000,"Oslo"],"temperatureC":-12,"humidity":95
    }))
    .unwrap();
    assert_eq!(sun_pillar(&r, 5., 1.), 0.36);
    for alt in [-1., 0., 15., 40.] {
      assert_eq!(sun_pillar(&r, alt, 1.), 0.);
    }
    assert_eq!(sun_pillar(&r, 5., 0.), 0.);
    r.humidity = Some(55.);
    assert_eq!(sun_pillar(&r, 5., 1.), 0.);
    r.humidity = Some(95.);
    r.temperature = Some(2.);
    assert_eq!(sun_pillar(&r, 5., 1.), 0.);
    r.temperature = Some(-12.);
    r.time += 1200000;
    assert_eq!(sun_pillar(&r, 5., 1.), 0.);
  }

  #[test]
  fn rain_dries_only_on_scheduled_local_frames() {
    let dir = tempfile::tempdir().unwrap();
    let mut r: Request = serde_json::from_value(json!({
      "time":10000000, "preview":true, "scheduled":true, "source":"",
      "weather":"cloud-rain", "observation":[10000,"Oslo"]
    }))
    .unwrap();
    let sample = |r: &Request| rain_history(r, dir.path()).0;
    assert_eq!(sample(&r), 0.);
    assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 0);
    r.preview = false;
    assert_eq!(sample(&r), 0.);
    r.weather = "sun".into();
    r.time += 1200000;
    assert_eq!(rain_history(&r, dir.path()).1, 0.);
    r.observation = Some((11200, "Oslo".into()));
    assert!(rain_history(&r, dir.path()).1 > 0.);
    r.time += 1500000;
    r.observation = Some((12700, "Oslo".into()));
    assert_eq!(rain_history(&r, dir.path()).1, 0.);
    assert_eq!(sample(&r), 0.36);
    r.observation = Some((12700, "Bergen".into()));
    assert_eq!(sample(&r), 0.);
    r.observation = None;
    assert_eq!(sample(&r), 0.);
    r.time += 2700000;
    r.observation = Some((15400, "Oslo".into()));
    assert_eq!(sample(&r), 0.);
  }

  #[test]
  fn weather_fallback_preserves_the_original_and_conditions_are_distinct() {
    let sample = |icon| {
      Weather::from_icon(icon).row(0.95, [150.; 3], [250.; 3])([60., 80., 100.], 0.5, true, 0.5)
    };
    assert_eq!(sample(""), [60., 80., 100.]);
    assert_eq!(sample("unknown"), sample(""));
    assert!(Weather::from_icon("moon").clear);
    assert!(Weather::from_icon("cloud-moon").cover < Weather::from_icon("cloud").cover);
    assert!(Weather::from_icon("cloud-drizzle").rain < Weather::from_icon("cloud-rain").rain);
    assert!(sample("cloud-snow")[0] > sample("cloud-rain")[0]);
    assert!(sample("cloud-fog")[0] > sample("cloud")[0]);
  }

  #[test]
  fn ambient_offsets_are_bounded_and_still_between_updates() {
    assert_eq!(Ambient::at(123456789, false), Ambient::default());
    let minute = 60_000;
    let start = Ambient::at(0, true);
    assert_eq!(Ambient::at(5 * minute - 1, true), start);
    let five = Ambient::at(5 * minute, true);
    assert_ne!(five.aurora_ms, start.aurora_ms);
    assert_eq!(five.clouds, start.clouds);
    assert_eq!(five.water, start.water);
    let ten = Ambient::at(10 * minute, true);
    assert_ne!(ten.clouds, start.clouds);
    assert_ne!(ten.water, start.water);
    assert_eq!(ten.mist, start.mist);
    assert_ne!(Ambient::at(15 * minute, true).mist, start.mist);
    for slot in -144..144 {
      let a = Ambient::at(slot * 10 * minute, true);
      let b = Ambient::at((slot + 1) * 10 * minute, true);
      assert!((b.clouds - a.clouds).abs() < 0.0032);
      assert!((b.water - a.water).abs() < 0.0006);
    }
  }

  #[test]
  fn desktop_and_accelerated_lock_use_the_same_location() {
    let desktop = request_at_location(
      r#"{"source":"scene:fuji","time":1798675200000,"preview":false}"#,
    )
    .unwrap();
    let lock = super::super::lock_frame::showcase_request(desktop.time, &desktop.source, "");
    assert_eq!(lock["latitude"], desktop.latitude);
    assert_eq!(lock["longitude"], desktop.longitude);
  }

  #[test]
  fn timezone_coordinates() {
    let fortaleza = "BR\t-0343-03830\tAmerica/Fortaleza\tBrazil";
    let (lat, lon) = zone_location(fortaleza, "America/Fortaleza").unwrap();
    assert!((lat + 3.71667).abs() < 0.00001);
    assert_eq!(lon, -38.5);
    let table = "DK\t+5540+01235\tEurope/Copenhagen\nBR\t-2332-04637\tAmerica/Sao_Paulo\tBrazil\nUS\t+404251-0740023\tAmerica/New_York";
    let (lat, lon) = zone_location(table, "America/Sao_Paulo").unwrap();
    assert!((lat + 23.53333).abs() < 0.00001);
    assert!((lon + 46.61667).abs() < 0.00001);
    let (lat, lon) = zone_location(table, "America/New_York").unwrap();
    assert!((lat - 40.71417).abs() < 0.00001);
    assert!((lon + 74.00639).abs() < 0.00001);
    assert_eq!(zone_location(table, "UTC"), None);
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
      weather: String::new(),
      observation: None,
      temperature: None,
      humidity: None,
      pack: None,
      mist: 0.,
      cloud_cover: None,
      damp: 0.,
      droplets: 0.,
      season_date: String::new(),
      ambient: false,
      displays: vec![],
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
    r.ambient = true;
    r.time = 1718928000000;
    let night = solar(&r, r.time).unwrap().0;
    assert_eq!(next_frame(&r, night).unwrap(), r.time + 600_000);
    r.source = "scene:lofoten".into();
    assert_eq!(next_frame(&r, night).unwrap(), r.time + 300_000);
    r.source = "file:///photo.png".into();
    assert_eq!(next_frame(&r, night).unwrap(), r.time + 900_000);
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
      weather: String::new(),
      observation: None,
      temperature: None,
      humidity: None,
      pack: None,
      mist: 0.,
      cloud_cover: None,
      damp: 0.,
      droplets: 0.,
      season_date: String::new(),
      ambient: false,
      displays: vec![],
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
