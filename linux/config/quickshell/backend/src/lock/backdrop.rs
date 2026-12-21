//! Optional X11 decoration. Publish only complete composites; any error or
//! timeout lets blurlock immediately exec i3lock with a black background.
use qs_backend::query;
use sha2::{Digest, Sha256};
use std::{
  env, fs, io,
  os::unix::fs::MetadataExt,
  path::{Path, PathBuf},
  process::Command,
  time::{Duration, Instant},
};

fn geometry(word: &str) -> Option<(u32, u32, u32, u32)> {
  let (size, offsets) = word.split_once('+')?;
  let (w, h) = size.split_once('x')?;
  let (x, y) = offsets.split_once('+')?;
  let (w, h) = (w.parse().ok()?, h.parse().ok()?);
  (w > 0 && h > 0).then_some((w, h, x.parse().ok()?, y.parse().ok()?))
}

pub fn render(image: &Path) -> io::Result<()> {
  let end = Instant::now() + Duration::from_millis(1750);
  let source = fs::metadata(image)?;
  if !source.is_file() {
    return Err(io::Error::other("Invalid background"));
  }
  let screens: Vec<_> =
    if let Some(outputs) = crate::randr::outputs(crate::randr::Read::Screens, end) {
      outputs
        .into_iter()
        .filter_map(|o| {
          let (w, h, x, y) = o.geometry?;
          Some((w, h, x.try_into().ok()?, y.try_into().ok()?))
        })
        .collect()
    } else {
      if Instant::now() >= end {
        return Err(io::ErrorKind::TimedOut.into());
      }
      let config = query::run_until(Command::new("xrandr").arg("--query"), end, None)?;
      if !config.status.success() {
        return Err(io::Error::other("No X11 outputs"));
      }
      String::from_utf8_lossy(&config.stdout)
        .lines()
        .filter(|s| s.split_whitespace().nth(1) == Some("connected"))
        .filter_map(|s| s.split_whitespace().find_map(geometry))
        .collect()
    };
  if screens.is_empty() {
    return Err(io::Error::other("No X11 outputs"));
  }
  let dir = env::var_os("XDG_CACHE_HOME")
    .map(PathBuf::from)
    .unwrap_or(crate::settings::home()?.join(".cache"))
    .join("i3lock/img");
  fs::create_dir_all(&dir)?;
  let key = Sha256::digest(format!(
    "{}:{}:{}:{}:{}:{screens:?}",
    source.dev(),
    source.ino(),
    source.size(),
    source.ctime(),
    source.ctime_nsec()
  ));
  let target = dir.join(format!("{key:x}.png"));
  if !target.metadata().is_ok_and(|m| m.len() > 0) {
    let mut width = 0;
    let mut height = 0;
    let mut layers = Vec::new();
    for (w, h, x, y) in screens {
      width = width.max(w.saturating_add(x));
      height = height.max(h.saturating_add(y));
      layers.push((format!("{w}x{h}"), format!("+{x}+{y}")));
    }
    let tmp = tempfile::Builder::new().suffix(".png").tempfile_in(&dir)?;
    let mut cmd = Command::new("convert");
    cmd.args(["-size", &format!("{width}x{height}"), "xc:black", "+size"]);
    for (size, offset) in layers {
      cmd.arg("(").arg(image).args([
        "-resize",
        &format!("{size}^"),
        "-gravity",
        "Center",
        "-crop",
        &format!("{size}+0+0"),
        "+repage",
        ")",
        "-gravity",
        "NorthWest",
        "-colorspace",
        "sRGB",
        "-type",
        "TrueColor",
        "-geometry",
        &offset,
        "-composite",
      ]);
    }
    // Match the 8-bit black canvas used by blurlock.
    if !query::run_until(cmd.args(["-depth", "8"]).arg(tmp.path()), end, None)?
      .status
      .success()
      || tmp.path().metadata()?.len() == 0
    {
      return Err(io::Error::other("Could not compose background"));
    }
    tmp.persist(&target).map_err(|e| e.error)?;
  }
  println!("{}", target.display());
  Ok(())
}
