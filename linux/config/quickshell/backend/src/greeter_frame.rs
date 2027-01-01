use gdk_pixbuf::{InterpType, Pixbuf};
use serde_json::{json, Value};
use std::{env, fs, io, os::unix::fs::DirBuilderExt, path::PathBuf, process::Command};

// The login screen uses only the staged public executable and images.
pub(super) fn prepare(time: Option<i64>) -> io::Result<String> {
  let exe = env::current_exe()?;
  let (sharp, blur) = if let Some(time) = time {
    let dir = env::var_os("XDG_RUNTIME_DIR")
      .map(PathBuf::from)
      .filter(|p| p.is_absolute())
      .ok_or_else(super::invalid)?
      .join("qs-greeter");
    fs::DirBuilder::new()
      .mode(0o700)
      .recursive(true)
      .create(&dir)?;
    let sharp = dir.join("sharp.png");
    let stamp = chrono::DateTime::from_timestamp_millis(time).ok_or_else(super::invalid)?;
    let scene = env::var("GREETER_SCENE").unwrap_or_else(|_| "fuji".into());
    let result = crate::query::run(
      Command::new(exe.with_file_name("dayridge"))
        .env_clear()
        .env("HOME", &dir)
        .args(["render", &scene])
        .arg(&sharp)
        .args([
          "--size",
          "1600x900",
          "--location",
          "35,0",
          "--at",
          &stamp.to_rfc3339(),
        ]),
      15,
      None,
    )?;
    if !result.status.success() {
      return Err(io::Error::other(
        String::from_utf8_lossy(&result.stderr).into_owned(),
      ));
    }
    (sharp, dir.join("blur.jpg"))
  } else {
    (
      exe.with_file_name("sharp.jpg"),
      exe.with_file_name("blur.jpg"),
    )
  };
  let pix = Pixbuf::from_file_at_scale(&sharp, 640, 640, true).map_err(io::Error::other)?;
  if time.is_some() {
    let small = pix
      .scale_simple(32, 18, InterpType::Bilinear)
      .and_then(|p| p.scale_simple(640, 360, InterpType::Bilinear))
      .ok_or_else(super::invalid)?;
    let tmp = tempfile::NamedTempFile::new_in(blur.parent().unwrap())?;
    small
      .savev(tmp.path(), "jpeg", &[("quality", "92")])
      .map_err(io::Error::other)?;
    tmp.persist(&blur)?;
  }
  let mut frame = treatment(&pix);
  frame["sharp"] = json!(gdk_pixbuf::glib::filename_to_uri(sharp, None)
    .map_err(io::Error::other)?
    .as_str());
  frame["blur"] = json!(gdk_pixbuf::glib::filename_to_uri(blur, None)
    .map_err(io::Error::other)?
    .as_str());
  Ok(frame.to_string())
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
        sum +=
          21 * u32::from(bytes[i]) + 72 * u32::from(bytes[i + 1]) + 7 * u32::from(bytes[i + 2]);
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
