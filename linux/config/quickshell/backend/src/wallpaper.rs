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
  io::{self, BufRead, BufReader, Read, Write},
  os::unix::net::UnixStream,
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
    let monitors: Value = qs_backend::hypr::json("monitors", 15).ok()?;
    let monitor = monitors
      .as_array()?
      .iter()
      .find(|m| m["focused"] == true)
      .unwrap_or(&monitors[0]);
    return Some((monitor["width"].as_u64()?, monitor["height"].as_u64()?));
  }
  if let Some(outputs) = crate::randr::query(crate::randr::Read::Screens) {
    let (w, h, _, _) = outputs
      .into_iter()
      .filter(|o| o.geometry.is_some())
      .max_by_key(|o| o.primary)?
      .geometry?;
    return Some((w.into(), h.into()));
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
fn image_size(path: &Path) -> Option<(u64, u64)> {
  if !image(path) {
    return None;
  }
  let size = imagesize::size(path).ok()?;
  (size.width > 0 && size.height > 0).then_some((size.width as u64, size.height as u64))
}

pub fn previews(input: UnixStream, out: crate::server::Output) -> io::Result<()> {
  #[derive(serde::Deserialize)]
  struct Request {
    id: u64,
    path: PathBuf,
  }
  for line in BufReader::new(input).lines() {
    let req: Request = serde_json::from_str(&line?)?;
    let size = req
      .path
      .is_absolute()
      .then(|| image_size(&req.path))
      .flatten();
    out.data(serde_json::json!({"id":req.id,"size":size}))?;
  }
  Ok(())
}

fn matches(images: &[PathBuf], w: u64, h: u64) -> HashSet<PathBuf> {
  images
    .iter()
    .filter(|path| {
      image_size(path).is_some_and(|(x, y)| {
        let ratio = (x as f64 * h as f64) / (y as f64 * w as f64);
        x >= w && y >= h && (0.85..=1. / 0.85).contains(&ratio)
      })
    })
    .cloned()
    .collect()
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
  println!("{}", apply(&args)?);
  Ok(())
}

pub fn action(args: &[&str]) -> io::Result<String> {
  let ["wallpaper", rest @ ..] = args else {
    return Err(io::Error::other("Invalid wallpaper action"));
  };
  apply(rest)
}

fn apply(args: &[&str]) -> io::Result<String> {
  let data = load()?;
  let prefs = &data["wallpaper"];
  let dest = home()?.join("wallpaper.png");
  let selected = match args {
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
  Ok(selected.display().to_string())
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
