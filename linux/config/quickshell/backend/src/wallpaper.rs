//! Prepare a replacement alongside wallpaper.png and put the previous
//! image back if the active session's wallpaper backend rejects it.
use crate::settings::{home, load, local_file};
use qs_backend::query;
use serde_json::Value;
use std::{
  collections::HashSet,
  env,
  ffi::OsString,
  fs::{self, File},
  io::{self, Read, Write},
  path::{Path, PathBuf},
  process::Command,
};
use tempfile::NamedTempFile;

fn local(value: &str) -> io::Result<PathBuf> {
  if value.starts_with("file:") {
    return local_file(value);
  }
  if value == "~" {
    return home();
  }
  if let Some(relative) = value.strip_prefix("~/") {
    return Ok(home()?.join(relative.trim_start_matches('/')));
  }
  Ok(value.into())
}
fn image(path: &Path) -> bool {
  path.extension().is_some_and(|ext| {
    ["jpg", "jpeg", "png", "webp", "bmp", "gif"]
      .iter()
      .any(|s| ext.eq_ignore_ascii_case(s))
  }) && path.is_file()
}
fn checked(cmd: &mut Command) -> io::Result<String> {
  let output = query::run(cmd, 15, None)?;
  if !output.status.success() {
    return Err(io::Error::other(format!(
      "{} failed: {}",
      cmd.get_program().to_string_lossy(),
      String::from_utf8_lossy(&output.stderr).trim()
    )));
  }
  Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}
fn wayland() -> bool {
  env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland")
}
fn restore(path: &Path) -> io::Result<()> {
  if !path.is_file() {
    return Err(io::Error::other(
      "No saved wallpaper. Choose an image or use Shuffle now.",
    ));
  }
  if wayland() {
    checked(Command::new("awww").arg("img").arg(path).args([
      "--resize",
      "crop",
      "--transition-type",
      "wipe",
    ]))?;
  } else {
    checked(Command::new("xwallpaper").arg("--zoom").arg(path))?;
  }
  Ok(())
}
fn same(a: &Path, b: &Path) -> io::Result<bool> {
  if !b.is_file() || a.metadata()?.len() != b.metadata()?.len() {
    return Ok(false);
  }
  let (mut left, mut right) = (File::open(a)?, File::open(b)?);
  let (mut x, mut y) = ([0; 16384], [0; 16384]);
  loop {
    let n = left.read(&mut x)?;
    if n == 0 {
      return Ok(true);
    }
    right.read_exact(&mut y[..n])?;
    if x[..n] != y[..n] {
      return Ok(false);
    }
  }
}
fn copy(from: &mut impl Read, to: &mut impl Write, skip_io: bool) -> io::Result<bool> {
  let mut buf = [0; 65536];
  loop {
    match from.read(&mut buf) {
      Ok(0) => return Ok(true),
      Ok(n) => to.write_all(&buf[..n])?,
      Err(e) if skip_io && e.raw_os_error() == Some(libc::EIO) => return Ok(false),
      Err(e) => return Err(e),
    }
  }
}
fn choose(path: &Path, dest: &Path, shuffle: bool, crop: Option<(&str, &str)>) -> io::Result<bool> {
  if !image(path) {
    return Err(io::Error::other("Choose a supported image file"));
  }
  let dir = dest.parent().unwrap();
  let mut tmp = NamedTempFile::new_in(dir)?;
  if let Some((size, gravity)) = crop {
    let valid = |s: &str| {
      !s.is_empty() && s.len() <= 5 && !s.starts_with('0') && s.bytes().all(|c| c.is_ascii_digit())
    };
    if !size
      .split_once('x')
      .is_some_and(|(w, h)| valid(w) && valid(h))
      || !matches!(gravity, "NorthWest" | "Center" | "SouthEast")
    {
      return Err(io::Error::other("Invalid wallpaper crop."));
    }
    checked(
      Command::new("magick")
        .arg(format!("{}[0]", path.canonicalize()?.display()))
        .args([
          "-auto-orient",
          "-resize",
          &format!("{size}^"),
          "-gravity",
          gravity,
          "-extent",
          size,
          &format!("png:{}", tmp.path().display()),
        ]),
    )?;
  } else {
    let mut source = match File::open(path) {
      Err(e) if shuffle && e.raw_os_error() == Some(libc::EIO) => return Ok(false),
      result => result?,
    };
    if !copy(&mut source, &mut tmp, shuffle)? {
      return Ok(false);
    }
  }
  if shuffle && same(tmp.path(), dest)? {
    return Ok(false);
  }
  let backup = if dest.is_file() {
    let mut file = NamedTempFile::new_in(dir)?;
    io::copy(&mut File::open(dest)?, &mut file)?;
    Some(file)
  } else {
    None
  };
  tmp.persist(dest).map_err(|e| e.error)?;
  if let Err(err) = restore(dest) {
    if let Some(file) = backup {
      file.persist(dest).map_err(|e| e.error)?;
    } else {
      fs::remove_file(dest)?;
    }
    return Err(err);
  }
  Ok(true)
}
fn dimensions() -> Option<(u64, u64)> {
  if wayland() {
    let monitors: Value =
      serde_json::from_str(&checked(Command::new("hyprctl").args(["monitors", "-j"])).ok()?)
        .ok()?;
    let monitor = monitors
      .as_array()?
      .iter()
      .find(|m| m["focused"] == true)
      .unwrap_or(&monitors[0]);
    return Some((monitor["width"].as_u64()?, monitor["height"].as_u64()?));
  }
  let raw = checked(Command::new("xrandr").arg("--current")).ok()?;
  let line = raw
    .lines()
    .filter(|s| s.contains(" connected "))
    .max_by_key(|s| s.contains(" primary "))?;
  let (w, h) = line
    .split_whitespace()
    .find_map(|s| s.split_once('+')?.0.split_once('x'))?;
  Some((w.parse().ok()?, h.parse().ok()?))
}
fn matches(images: &[PathBuf], w: u64, h: u64) -> HashSet<PathBuf> {
  let fits = |s: &str| {
    let Some((x, y)) = s.trim().split_once(' ') else {
      return false;
    };
    let (Ok(x), Ok(y)) = (x.parse::<u64>(), y.parse::<u64>()) else {
      return false;
    };
    let ratio = (x as f64 * h as f64) / (y as f64 * w as f64);
    x >= w && y >= h && (0.85..=1. / 0.85).contains(&ratio)
  };
  let mut selected = HashSet::new();
  for batch in images.chunks(128) {
    let mut cmd = Command::new("magick");
    cmd.args(["identify", "-ping", "-format", "%i\t%w %h\n"]);
    let mut count = 0;
    for path in batch {
      let mut first = path.as_os_str().to_owned();
      first.push("[0]");
      if path.as_os_str().as_encoded_bytes().contains(&b'\n') {
        if checked(
          Command::new("magick")
            .args(["identify", "-ping", "-format", "%w %h"])
            .arg(first),
        )
        .is_ok_and(|s| fits(&s))
        {
          selected.insert(path.clone());
        }
      } else {
        cmd.arg(first);
        count += 1;
      }
    }
    if count == 0 {
      continue;
    }
    // A single corrupt file can fail the batch; keep other named matches.
    if let Ok(out) = query::run(&mut cmd, 15, None) {
      for line in String::from_utf8_lossy(&out.stdout).lines() {
        if let Some((name, size)) = line.rsplit_once('\t') {
          if fits(size) {
            selected.insert(PathBuf::from(name));
          }
        }
      }
    }
  }
  selected
}
fn random(folder: &Path, dest: &Path) -> io::Result<PathBuf> {
  if !folder.is_dir() {
    return Err(io::Error::other(format!(
      "Wallpaper folder does not exist: {}",
      folder.display()
    )));
  }
  let mut images = Vec::new();
  let mut dirs = vec![folder.to_owned()];
  while let Some(path) = dirs.pop() {
    for entry in fs::read_dir(path)?.flatten() {
      if entry.file_type()?.is_dir() {
        dirs.push(entry.path());
      } else if image(&entry.path()) {
        images.push(entry.path());
      }
    }
  }
  if images.is_empty() {
    return Err(io::Error::other("No supported images in wallpaper folder"));
  }
  let selected = dimensions()
    .filter(|(w, h)| *w > 0 && *h > 0)
    .map(|(w, h)| matches(&images, w, h))
    .unwrap_or_default();
  fastrand::shuffle(&mut images);
  for preferred in [true, false] {
    for path in &images {
      if selected.contains(path) == preferred && choose(path, dest, true, None)? {
        return Ok(path.clone());
      }
    }
  }
  Err(io::Error::other(
    "No different wallpaper found in wallpaper folder",
  ))
}
pub fn run(args: &[OsString]) -> io::Result<()> {
  let args = args
    .iter()
    .map(|s| {
      s.to_str()
        .ok_or_else(|| io::Error::other("Invalid wallpaper path"))
    })
    .collect::<io::Result<Vec<_>>>()?;
  let data = load()?;
  let prefs = &data["wallpaper"];
  let dest = home()?.join("wallpaper.png");
  let selected = match args.as_slice() {
    ["choose", path, rest @ ..] => {
      let crop = match rest {
        [] => None,
        ["--crop", size, gravity] => Some((*size, *gravity)),
        _ => return Err(io::Error::other("Invalid wallpaper crop.")),
      };
      let path = local(path)?;
      choose(&path, &dest, false, crop)?;
      path
    }
    [action]
      if *action == "restore" || *action == "startup" && prefs["startupMode"] == "restore" =>
    {
      restore(&dest)?;
      dest
    }
    ["random" | "startup"] | ["random", ""] => {
      random(&local(prefs["folder"].as_str().unwrap())?, &dest)?
    }
    ["random", folder] => random(&local(folder)?, &dest)?,
    _ => return Err(io::Error::other("Invalid wallpaper action")),
  };
  println!("{}", selected.display());
  Ok(())
}

#[test]
fn skip_only_source_io_failures_during_shuffle() {
  struct Broken;
  impl Read for Broken {
    fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
      Err(io::Error::from_raw_os_error(libc::EIO))
    }
  }
  impl Write for Broken {
    fn write(&mut self, _: &[u8]) -> io::Result<usize> {
      Err(io::Error::from_raw_os_error(libc::EIO))
    }
    fn flush(&mut self) -> io::Result<()> {
      Ok(())
    }
  }
  assert!(!copy(&mut Broken, &mut io::sink(), true).unwrap());
  assert!(copy(&mut Broken, &mut io::sink(), false).is_err());
  assert!(copy(&mut &b"image"[..], &mut Broken, true).is_err());
}
