//! Shared by the saver and the authentication window. Never publish a
//! simulated time to the desktop, its history, or the settings preview.
use super::*;
use gdk_pixbuf::{InterpType, Pixbuf};
use std::os::unix::fs::MetadataExt;

fn on_ac() -> bool {
  let Ok(supplies) = fs::read_dir("/sys/class/power_supply") else {
    return false;
  };
  !supplies.flatten().any(|entry| {
    fs::read_to_string(entry.path().join("status")).is_ok_and(|s| s.trim() == "Discharging")
  })
}

fn showcase_time(start: i64, now: i64) -> Option<i64> {
  // One simulated hour per 15 seconds.
  let elapsed = now.checked_sub(start)?.checked_sub(60)?;
  if elapsed < 0 {
    return None;
  }
  Some((start + 60 + elapsed / 15 * 3600) * 1000)
}

fn accelerated(options: &Value, now: i64) -> Option<(Value, i64)> {
  if options["acceleratedDaylight"] != true || !on_ac() {
    return None;
  }
  let collection = collection::Collection::load().ok()?;
  let state = collection.read().ok()?;
  let paused = state.other.get("pausedUntil").and_then(Value::as_i64).unwrap_or(0);
  if state.mode != "daylight" || paused == -1 || paused > now {
    return None;
  }
  let start = env::var("QS_LOCK_EPOCH")
    .ok()?
    .parse::<i64>()
    .ok()?
    .clamp(0, now);
  let Some(time) = showcase_time(start, now) else {
    return Some((Value::Null, start + 60));
  };
  let mut source = state.rules.get("daylight").cloned().unwrap_or_default();
  if !daylight::SCENES.contains(&source.as_str()) {
    source = uri(
      &collection
        .resolve(&source, state.enabled && collection.mirror.is_dir())
        .ok()?,
    );
  }
  let season_date = if state.other.get("seasonalVariation") == Some(&Value::Bool(true)) {
    daylight::today().ok()?
  } else {
    String::new()
  };
  Some((
    showcase_request(time, &source, &season_date),
    now + 15 - (now - start) % 15,
  ))
}

pub(super) fn showcase_request(time: i64, source: &str, season_date: &str) -> Value {
  let (latitude, longitude) = daylight::local_location(time);
  json!({
    "time":time, "preview":false, "source":source, "seasonDate":season_date,
    "latitude":latitude, "longitude":longitude
  })
}

// Sample the already decoded thumbnail once per revision. Prefer the less
// detailed band only when there is a meaningful difference in contrast.
fn treatment(pix: &Pixbuf) -> Value {
  let bytes = pix.read_pixel_bytes();
  let mut light = 0.;
  let mut rgb = [0u32; 3];
  let mut bands = [[255., 0.]; 2];
  for y in 1..7 {
    for x in 3..7 {
      let i = (pix.rowstride() * (pix.height() * y / 10)
        + pix.n_channels() * (pix.width() * x / 10)) as usize;
      let luma = 0.21 * bytes[i] as f64 + 0.72 * bytes[i + 1] as f64 + 0.07 * bytes[i + 2] as f64;
      let band = &mut bands[usize::from(y >= 4)];
      band[0] = luma.min(band[0]);
      band[1] = luma.max(band[1]);
      if y >= 3 {
        light += luma;
        for c in 0..3 {
          rgb[c] += u32::from(bytes[i + c]);
        }
      }
    }
  }
  let [r, g, b] = rgb.map(|v| 168 + v * 87 / (16 * 255));
  // A small grid travels with the cached frame. Each cell averages four
  // samples so a single highlight cannot change an entire label's outline.
  let mut luma = [0u8; 9 * 7];
  for (cell, value) in luma.iter_mut().enumerate() {
    let mut sum = 0u32;
    for dy in [1, 3] {
      for dx in [1, 3] {
        let x = pix.width() * (cell as i32 % 9 * 4 + dx) / 36;
        let y = pix.height() * (cell as i32 / 9 * 4 + dy) / 28;
        let i = (y * pix.rowstride() + x * pix.n_channels()) as usize;
        sum += 21 * u32::from(bytes[i]) + 72 * u32::from(bytes[i + 1]) + 7 * u32::from(bytes[i + 2]);
      }
    }
    *value = (sum / 400) as u8;
  }
  json!({
    "luma": luma.as_slice(),
    "aspect": f64::from(pix.width()) / f64::from(pix.height()),
    "shade": (light / (16. * 255.) * 0.54).clamp(0.05, 0.52),
    "accent": format!("#{r:02x}{g:02x}{b:02x}"),
    "upper": bands[0][1] - bands[0][0] + 40. < bands[1][1] - bands[1][0]
  })
}

// The greeter never opens an account's preferences or wallpaper collection.
// Use the installed public pair, or render a fixed scene in its own runtime.
pub fn greeter_frame(local_time: Option<i64>) -> io::Result<String> {
  let (source, blur) = if let Some(time) = local_time {
    let dir = env::var_os("XDG_RUNTIME_DIR")
      .map(PathBuf::from)
      .filter(|p| p.is_absolute())
      .ok_or_else(|| invalid("Missing runtime directory"))?
      .join("qs-greeter");
    ensure(&dir)?;
    let source = dir.join("sharp.png");
    let scene = env::var("GREETER_SCENE").unwrap_or_else(|_| "fuji".into());
    let source_id = format!("scene:{scene}");
    if !daylight::SCENES.contains(&source_id.as_str()) {
      return Err(invalid("Invalid public landscape"));
    }
    daylight::showcase(
      json!({"source":source_id,"time":time,"preview":false,"latitude":35,"longitude":0}),
      &source,
    )?;
    (source, dir.join("blur.jpg"))
  } else {
    let exe = env::current_exe()?;
    (exe.with_file_name("sharp.jpg"), exe.with_file_name("blur.jpg"))
  };
  let pix = Pixbuf::from_file_at_scale(&source, 640, 640, true).map_err(io::Error::other)?;
  if local_time.is_some() {
    let small = pix.scale_simple(32, 18, InterpType::Bilinear)
      .and_then(|p| p.scale_simple(640, 360, InterpType::Bilinear))
      .ok_or_else(|| invalid("Cannot scale greeter image"))?;
    let tmp = tempfile::NamedTempFile::new_in(blur.parent().unwrap())?;
    small.savev(tmp.path(), "jpeg", &[("quality", "92")]).map_err(io::Error::other)?;
    tmp.persist(&blur)?;
  }
  let mut frame = treatment(&pix);
  frame["sharp"] = json!(uri(&source));
  frame["blur"] = json!(uri(&blur));
  Ok(frame.to_string())
}

#[test]
fn contrast_tracks_the_center_of_the_image() {
  let pix = Pixbuf::new(gdk_pixbuf::Colorspace::Rgb, false, 8, 10, 10).unwrap();
  pix.fill(0x000000ff);
  assert_eq!(treatment(&pix)["shade"], 0.05);
  pix.fill(0xffffffff);
  assert_eq!(treatment(&pix)["shade"], 0.52);
}

pub(super) fn publish(outputs: &[String]) -> io::Result<()> {
  let prefs: Value = read(
    &env::var_os("DOTFILES_PREFERENCES")
      .map(PathBuf::from)
      .unwrap_or(home()?.join("dotfiles/linux/config/system-settings/preferences.json")),
  )?;
  let options = &prefs["lockScreen"];
  let now = std::time::SystemTime::now()
    .duration_since(std::time::UNIX_EPOCH)
    .map_err(io::Error::other)?
    .as_secs() as i64;
  let (request, next) = accelerated(options, now).unwrap_or_default();
  let dir = xdg("XDG_CACHE_HOME", ".cache")?.join("dotfiles/lock");
  ensure(&dir)?;
  let guard = fs::File::create(dir.join("frame.lock"))?;
  flock(&guard, FlockOperation::LockExclusive)?;
  let desktop = home()?.join("wallpaper.png");
  let mut frame = prepare(&dir, &desktop, options, &request)?;
  if request.is_null() && !outputs.is_empty() {
    let mut variants = BTreeMap::new();
    let mut by_output = BTreeMap::new();
    for (name, path) in display::lock_sources(outputs).unwrap_or_default() {
      // Mirrored resolutions share a blur and a contrast sample.
      let variant = variants.entry(path.clone()).or_insert_with(|| {
        let cache = dir.join(path.file_stem()?);
        ensure(&cache).ok()?;
        prepare(&cache, &path, options, &Value::Null).ok()
      });
      if let Some(value) = variant {
        by_output.insert(name, value.clone());
      }
    }
    frame["outputs"] = json!(by_output);
  }
  frame["next"] = json!(next);
  println!("{frame}");
  Ok(())
}

fn prepare(dir: &Path, desktop: &Path, options: &Value, request: &Value) -> io::Result<Value> {
  let live = request.is_null();
  let stamp = if live {
    let m = fs::metadata(desktop)?;
    json!([m.ino(), m.mtime(), m.mtime_nsec(), m.len()])
  } else {
    request.clone()
  };
  let key = format!("{:x}", Sha256::digest(json!([stamp, options]).to_string()));
  let meta = dir.join("frame.json");
  let mut frame = read::<Value>(&meta).unwrap_or_default();
  let source = if live {
    desktop.to_owned()
  } else {
    dir.join("showcase.png")
  };
  let blurred = dir.join("prompt.jpg");
  if frame["key"] != key || frame["luma"].is_null() || !source.is_file() || !blurred.is_file() {
    if !live {
      daylight::showcase(request.clone(), &source)?;
    }
    let (w, h) = image_size(&source).ok_or_else(|| invalid("Invalid wallpaper"))?;
    size(w as u32, h as u32)?;
    let pix = Pixbuf::from_file_at_scale(&source, 640, 640, true).map_err(io::Error::other)?;
    let amount = options["wallpaperBlur"].as_f64().unwrap_or(7.)
      * options["wallpaperBlurPasses"].as_f64().unwrap_or(3.).sqrt();
    // Downsample then interpolate once per revision. Qt's software renderer
    // only needs opacity changes during password entry.
    let factor = (amount * 1.6).clamp(1., 64.);
    let small = pix
      .scale_simple(
        ((pix.width() as f64 / factor) as i32).max(1),
        ((pix.height() as f64 / factor) as i32).max(1),
        InterpType::Bilinear,
      )
      .and_then(|p| p.scale_simple(pix.width(), pix.height(), InterpType::Bilinear))
      .ok_or_else(|| invalid("Cannot scale wallpaper"))?;
    let tmp = tempfile::NamedTempFile::new_in(&dir)?;
    small
      .savev(tmp.path(), "jpeg", &[("quality", "92")])
      .map_err(io::Error::other)?;
    tmp.persist(&blurred)?;
    frame = treatment(&pix);
    frame["key"] = json!(key);
    frame["sharp"] = json!(source);
    frame["blur"] = json!(if amount > 0. { &blurred } else { &source });
    frame["options"] = options.clone();
    let mut tmp = tempfile::NamedTempFile::new_in(&dir)?;
    serde_json::to_writer(&mut tmp, &frame)?;
    tmp.persist(&meta)?;
  }
  Ok(frame)
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn accent_stays_light_and_placement_avoids_detail() {
    let pix = Pixbuf::new(gdk_pixbuf::Colorspace::Rgb, false, 8, 10, 10).unwrap();
    pix.fill(0x0000ffff);
    let frame = treatment(&pix);
    assert_eq!(frame["accent"], "#a8a8ff");
    assert_eq!(frame["upper"], false);
    pix.new_subpixbuf(3, 5, 2, 2).fill(0xffffffff);
    assert_eq!(treatment(&pix)["upper"], true);
  }
  #[test]
  fn contrast_grid_keeps_opposite_corners_independent() {
    let pix = Pixbuf::new(gdk_pixbuf::Colorspace::Rgb, true, 8, 36, 28).unwrap();
    pix.fill(0x000000ff);
    pix.new_subpixbuf(0, 0, 4, 4).fill(0xffffffff);
    let frame = treatment(&pix);
    assert_eq!(frame["luma"][0], 255);
    assert_eq!(frame["luma"][1], 0);
    assert_eq!(frame["luma"][62], 0);
    assert_eq!(frame["aspect"], 36. / 28.);
  }
  #[test]
  fn showcase_starts_after_one_minute_and_advances_in_steps() {
    assert_eq!(showcase_time(100, 159), None);
    assert_eq!(showcase_time(100, 174), Some(160000));
    assert_eq!(showcase_time(100, 175), Some(3760000));
  }
}
