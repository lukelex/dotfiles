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

fn accelerated(prefs: &Value, now: i64) -> Option<(Value, i64)> {
  if prefs["lockScreen"]["acceleratedDaylight"] != true || !on_ac() {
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
    json!({
      "time":time, "preview":false, "source":source, "seasonDate":season_date,
      "latitude":prefs["display"]["latitude"], "longitude":prefs["display"]["longitude"]
    }),
    now + 15 - (now - start) % 15,
  ))
}

fn shade(pix: &Pixbuf) -> f64 {
  let bytes = pix.read_pixel_bytes();
  let mut light = 0.;
  for y in 3..7 {
    for x in 3..7 {
      let i = (pix.rowstride() * (pix.height() * y / 10)
        + pix.n_channels() * (pix.width() * x / 10)) as usize;
      light += 0.21 * bytes[i] as f64 + 0.72 * bytes[i + 1] as f64 + 0.07 * bytes[i + 2] as f64;
    }
  }
  (light / (16. * 255.) * 0.54).clamp(0.05, 0.52)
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
  Ok(json!({"sharp": uri(&source), "blur": uri(&blur), "shade": shade(&pix)}).to_string())
}

#[test]
fn contrast_tracks_the_center_of_the_image() {
  let pix = Pixbuf::new(gdk_pixbuf::Colorspace::Rgb, false, 8, 10, 10).unwrap();
  pix.fill(0x000000ff);
  assert_eq!(shade(&pix), 0.05);
  pix.fill(0xffffffff);
  assert_eq!(shade(&pix), 0.52);
}

pub(super) fn publish() -> io::Result<()> {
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
  let (request, next) = accelerated(&prefs, now).unwrap_or_default();
  let dir = xdg("XDG_CACHE_HOME", ".cache")?.join("dotfiles/lock");
  ensure(&dir)?;
  let guard = fs::File::create(dir.join("frame.lock"))?;
  flock(&guard, FlockOperation::LockExclusive)?;
  let desktop = home()?.join("wallpaper.png");
  let live = request.is_null();
  let stamp = if live {
    let m = fs::metadata(&desktop)?;
    json!([m.ino(), m.mtime(), m.mtime_nsec(), m.len()])
  } else {
    request.clone()
  };
  let key = format!("{:x}", Sha256::digest(json!([stamp, options]).to_string()));
  let meta = dir.join("frame.json");
  let mut frame = read::<Value>(&meta).unwrap_or_default();
  let source = if live {
    desktop
  } else {
    dir.join("showcase.png")
  };
  let blurred = dir.join("prompt.jpg");
  if frame["key"] != key || !source.is_file() || !blurred.is_file() {
    if !live {
      daylight::showcase(request, &source)?;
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
    frame = json!({"key":key, "sharp":source, "blur":if amount>0. {&blurred} else {&source},
      "shade":shade(&pix), "options":options});
    let mut tmp = tempfile::NamedTempFile::new_in(&dir)?;
    serde_json::to_writer(&mut tmp, &frame)?;
    tmp.persist(&meta)?;
  }
  frame["next"] = json!(next);
  println!("{frame}");
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn showcase_starts_after_one_minute_and_advances_in_steps() {
    assert_eq!(showcase_time(100, 159), None);
    assert_eq!(showcase_time(100, 174), Some(160000));
    assert_eq!(showcase_time(100, 175), Some(3760000));
  }
}
