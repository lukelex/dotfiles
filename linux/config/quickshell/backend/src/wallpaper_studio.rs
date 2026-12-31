//! Shared wallpaper engine for Settings, the picker and session startup.
mod collection;
mod daylight;
mod display;
mod lock_frame;
pub use lock_frame::greeter_frame;
mod mirror;
mod raster;
use crate::query;
pub use display::{apply, fullscreen};
use percent_encoding::{percent_decode_str, percent_encode, NON_ALPHANUMERIC};
use rustix::fs::{flock, FlockOperation};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::{
  collections::{BTreeMap, HashSet},
  env, fs, io,
  os::unix::ffi::OsStrExt,
  path::{Path, PathBuf},
  process::Command,
};

fn home() -> io::Result<PathBuf> {
  env::var_os("HOME")
    .map(PathBuf::from)
    .ok_or_else(|| invalid("Missing HOME."))
}

fn xdg(name: &str, fallback: &str) -> io::Result<PathBuf> {
  Ok(
    env::var_os(name)
      .map(PathBuf::from)
      .filter(|p| p.is_absolute())
      .unwrap_or(home()?.join(fallback)),
  )
}

fn ensure(dir: &Path) -> io::Result<()> {
  fs::DirBuilder::new()
    .mode(0o700)
    .recursive(true)
    .create(dir)
}

fn lock(path: &Path) -> io::Result<fs::File> {
  ensure(path.parent().unwrap())?;
  let file = fs::OpenOptions::new()
    .append(true)
    .create(true)
    .mode(0o600)
    .open(path)?;
  flock(&file, FlockOperation::NonBlockingLockExclusive)
    .map_err(|_| io::Error::other("Another wallpaper operation is running. Try again."))?;
  Ok(file)
}

fn save(path: &Path, data: &impl Serialize) -> io::Result<()> {
  let mut tmp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
  serde_json::to_writer(&mut tmp, data)?;
  tmp.flush()?;
  tmp.persist(path).map_err(|e| e.error)?;
  Ok(())
}

fn read<T: serde::de::DeserializeOwned + Default>(path: &Path) -> io::Result<T> {
  match fs::read(path) {
    Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
    Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(T::default()),
    Err(e) => Err(e),
  }
}

fn invalid(message: &str) -> io::Error {
  io::Error::new(io::ErrorKind::InvalidInput, message)
}

fn local(value: &str) -> io::Result<PathBuf> {
  let path = if let Some(raw) = value.strip_prefix("file://") {
    let raw = raw
      .strip_prefix("localhost/")
      .map(|p| format!("/{p}"))
      .unwrap_or_else(|| raw.to_string());
    PathBuf::from(
      percent_decode_str(&raw)
        .decode_utf8()
        .map_err(io::Error::other)?
        .as_ref(),
    )
  } else if let Some(relative) = value.strip_prefix("~/") {
    home()?.join(relative.trim_start_matches('/'))
  } else if value == "~" {
    home()?
  } else {
    PathBuf::from(value)
  };
  if !path.is_absolute()
    || path
      .components()
      .any(|p| p == std::path::Component::ParentDir)
  {
    return Err(invalid("Choose a local path."));
  }
  Ok(path)
}

fn uri(path: &Path) -> String {
  const ESCAPED: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
    .remove(b'/')
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');
  format!(
    "file://{}",
    percent_encode(path.as_os_str().as_bytes(), ESCAPED)
  )
}

fn supported(path: &Path) -> bool {
  path.extension().is_some_and(|ext| {
    ["png", "jpg", "jpeg", "webp", "gif", "bmp"]
      .iter()
      .any(|x| ext.eq_ignore_ascii_case(x))
  })
}
fn image(url: &str) -> io::Result<PathBuf> {
  let path = local(url)?;
  if !supported(&path) {
    return Err(invalid("Choose a supported image."));
  }
  Ok(path)
}

fn checked(command: &mut Command) -> io::Result<String> {
  let output = query::run(command, 15, None)?;
  if !output.status.success() {
    return Err(io::Error::other(format!(
      "Could not prepare wallpaper: {}",
      String::from_utf8_lossy(&output.stderr).trim()
    )));
  }
  Ok(String::from_utf8_lossy(&output.stdout).into_owned())
}

fn size(width: u32, height: u32) -> io::Result<()> {
  if !(1..=32768).contains(&width) || !(1..=32768).contains(&height) || width * height > 100_000_000
  {
    return Err(invalid("Unsupported wallpaper dimensions."));
  }
  Ok(())
}

#[derive(Deserialize, Serialize, Clone, Debug)]
struct Frame {
  width: u32,
  height: u32,
  mode: String,
  zoom: f64,
  x: f64,
  y: f64,
}

impl Frame {
  fn crop(&self, w: u32, h: u32) -> io::Result<[u32; 4]> {
    size(self.width, self.height)?;
    if w == 0
      || h == 0
      || !(1.0..=4.0).contains(&self.zoom)
      || !(0.0..=1.0).contains(&self.x)
      || !(0.0..=1.0).contains(&self.y)
    {
      return Err(invalid("Invalid crop position or zoom."));
    }
    let scale = (self.width as f64 / w as f64).max(self.height as f64 / h as f64) * self.zoom;
    let axis = |pixels: u32, target: u32, offset: f64| {
      let length = ((target as f64 / scale).round() as u32).clamp(1, pixels);
      (length, ((pixels - length) as f64 * offset).round() as u32)
    };
    let (cw, left) = axis(w, self.width, self.x);
    let (ch, top) = axis(h, self.height, self.y);
    Ok([cw, ch, left, top])
  }

  fn render(&self, path: &Path, target: &Path) -> io::Result<()> {
    size(self.width, self.height)?;
    let geometry = format!("{}x{}", self.width, self.height);
    let input = format!("{}[0]", path.canonicalize()?.display());
    let mut command = Command::new("magick");
    command.args(["-limit", "thread", "2", &input, "-auto-orient", "+repage"]);
    match self.mode.as_str() {
      "crop" => {
        self.crop(1, 1)?;
        if raster::attempt(
          path,
          target,
          Some(self),
          std::time::Instant::now() + std::time::Duration::from_secs(15),
        )?
        .is_some()
        {
          return Ok(());
        }
        let info = checked(Command::new("magick").args([
          &input,
          "-auto-orient",
          "-format",
          "%w %h",
          "info:",
        ]))?;
        let (width, height) = info
          .split_once(' ')
          .ok_or_else(|| invalid("Unknown image size."))?;
        let [cw, ch, left, top] = self.crop(
          width.parse().map_err(io::Error::other)?,
          height.parse().map_err(io::Error::other)?,
        )?;
        command.args([
          "-crop",
          &format!("{cw}x{ch}+{left}+{top}"),
          "+repage",
          "-resize",
          &format!("{geometry}!"),
        ]);
      }
      "color" | "blur" => {
        command.args(["(", "+clone"]);
        if self.mode == "color" {
          command.args(["-scale", "1x1!", "-scale", &format!("{geometry}!")]);
        } else {
          command.args([
            "-resize",
            "480x480>",
            "-blur",
            "0x12",
            "-resize",
            &format!("{geometry}^"),
            "-gravity",
            "center",
            "-extent",
            &geometry,
          ]);
        }
        command.args([
          ")",
          "+swap",
          "(",
          "+clone",
          "-resize",
          &geometry,
          ")",
          "-delete",
          "1",
          "-gravity",
          "center",
          "-compose",
          "over",
          "-composite",
        ]);
      }
      _ => return Err(invalid("Unsupported wallpaper framing.")),
    }
    checked(command.args(["-strip", &format!("png:{}", target.display())]))?;
    Ok(())
  }

  fn preview(mut self, path: &Path) -> io::Result<String> {
    size(self.width, self.height)?;
    let factor = (900.0 / self.width.max(self.height) as f64).min(1.0);
    self.width = (self.width as f64 * factor).round().max(1.0) as u32;
    self.height = (self.height as f64 * factor).round().max(1.0) as u32;
    let root = env::var_os("XDG_CACHE_HOME")
      .map(PathBuf::from)
      .or_else(|| env::var_os("HOME").map(|v| PathBuf::from(v).join(".cache")))
      .ok_or_else(|| invalid("No cache directory."))?
      .join("quickshell/wallpaper-padding");
    fs::create_dir_all(&root)?;
    let token = Sha256::digest(format!(
      "{path:?}:{:?}:{self:?}",
      path.metadata()?.modified()?
    ));
    let dest = root.join(format!("{token:x}.png"));
    if !dest.is_file() {
      let tmp = tempfile::NamedTempFile::new_in(&root)?;
      self.render(path, tmp.path())?;
      tmp.persist(&dest).map_err(|e| e.error)?;
      let mut entries: Vec<_> = fs::read_dir(root)?
        .flatten()
        .filter(|f| f.path().extension().is_some_and(|x| x == "png"))
        .collect();
      entries
        .sort_by_cached_key(|e| std::cmp::Reverse(e.metadata().and_then(|m| m.modified()).ok()));
      for entry in entries.into_iter().skip(12) {
        let _ = fs::remove_file(entry.path());
      }
    }
    Ok(uri(&dest))
  }
}

#[derive(Deserialize)]
struct Screen {
  name: String,
  x: i32,
  y: i32,
  width: u32,
  height: u32,
}

fn panorama(path: &Path, frame: Frame, screens: Vec<Screen>, directory: &Path) -> io::Result<()> {
  let mut seen = HashSet::new();
  if screens.len() < 2 || screens.len() > 32 {
    return Err(invalid("Select at least two displays."));
  }
  for s in &screens {
    size(s.width, s.height)?;
    if !seen.insert(&s.name) || s.x.unsigned_abs() > 100_000 || s.y.unsigned_abs() > 100_000 {
      return Err(invalid("Invalid display layout."));
    }
  }
  let left = screens.iter().map(|s| s.x).min().unwrap();
  let top = screens.iter().map(|s| s.y).min().unwrap();
  let width = screens
    .iter()
    .map(|s| (s.x - left) as u32 + s.width)
    .max()
    .unwrap();
  let height = screens
    .iter()
    .map(|s| (s.y - top) as u32 + s.height)
    .max()
    .unwrap();
  if (width, height) != (frame.width, frame.height) {
    return Err(invalid(
      "The panorama no longer matches the display layout.",
    ));
  }
  let canvas = directory.join("wallpaper.png");
  frame.render(path, &canvas)?;
  for screen in &screens {
    let rect = format!(
      "{}x{}+{}+{}",
      screen.width,
      screen.height,
      screen.x - left,
      screen.y - top
    );
    let target = directory.join(format!("{:x}.png", Sha256::digest(&screen.name)));
    checked(
      Command::new("magick")
        .arg(&canvas)
        .args(["-crop", &rect, "+repage"])
        .arg(target),
    )?;
  }
  Ok(())
}

pub fn image_size(path: &Path) -> Option<(usize, usize)> {
  if !path.is_absolute() || !supported(path) || !path.is_file() {
    return None;
  }
  let dim = imagesize::size(path).ok()?;
  (dim.width > 0 && dim.height > 0).then_some((dim.width, dim.height))
}

fn dimensions(urls: &[String]) -> io::Result<Value> {
  let mut result = json!({});
  for url in urls {
    if let Some(dim) = image_size(&image(url)?) {
      result[url] = json!(dim);
    }
  }
  Ok(result)
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Library {
  enabled: bool,
  limit: u64,
  favorites: Vec<String>,
  excluded: Vec<String>,
  minutes: u32,
  intervals: BTreeMap<String, u32>,
  folders: Vec<String>,
  album: String,
  albums: BTreeMap<String, Vec<String>>,
  rules: BTreeMap<String, String>,
  midnight_rotation: bool,
  landscape_shuffle: bool,
  landscape_weather: bool,
  landscape_collection: String,
  landscape_favorites_only: bool,
  landscape_choices: BTreeMap<String, String>,
  daylight_date: String,
  favorites_only: bool,
  #[serde(skip_serializing_if = "String::is_empty")]
  mode: String,
  #[serde(skip_serializing_if = "Option::is_none")]
  density: Option<u8>,
  // Preserve sync state and older clients' preferences under the mirror lock.
  #[serde(flatten)]
  other: BTreeMap<String, Value>,
}

fn valid_time(key: &str) -> bool {
  matches!(key.as_bytes(), [a, b, b':', c, d] if a.is_ascii_digit() && b.is_ascii_digit()
    && c.is_ascii_digit() && d.is_ascii_digit() && &key[..2] < "24" && &key[3..] < "60")
}

impl Library {
  fn edit(&mut self, source: &Path, mirror: &Path, action: &str, value: &str) -> io::Result<()> {
    match action {
      "addFolder" => {
        let path = local(value)?.canonicalize()?;
        if !path.is_dir() {
          return Err(invalid("Choose an existing folder."));
        }
        let mut roots = vec![
          source.to_owned(),
          mirror
            .parent()
            .ok_or_else(|| invalid("Missing mirror folder."))?
            .to_owned(),
        ];
        for url in &self.folders {
          roots.push(local(url)?);
        }
        for root in roots {
          let root = root.canonicalize().unwrap_or(root);
          if path.starts_with(&root) || root.starts_with(&path) {
            return Err(invalid(
              "Choose a folder outside the existing sources and offline storage.",
            ));
          }
        }
        self.folders.push(uri(&path));
      }
      "removeFolder" => {
        let removed = uri(&local(value)?);
        self.folders.retain(|url| *url != removed);
      }
      "density" => {
        self.density = Some(
          value
            .parse::<u8>()
            .ok()
            .filter(|n| *n <= 2)
            .ok_or_else(|| invalid("Invalid thumbnail size."))?,
        );
      }
      "applyDaylight" => {
        let rule = serde_json::to_string(&("daylight", value))?;
        self.edit(source, mirror, "rule", &rule)?;
        self.mode = "daylight".into();
      }
      "mode" => match value {
        "still" => {
          self.minutes = 0;
          self.mode = "shuffle".into();
        }
        "appearance"
          if !["light", "dark"]
            .iter()
            .all(|key| self.rules.contains_key(*key)) =>
        {
          return Err(invalid("Choose both light and dark images first."))
        }
        "time" if !self.rules.keys().any(|key| valid_time(key)) => {
          return Err(invalid("Add a time and wallpaper first."))
        }
        "appearance" | "time" | "shuffle" | "daylight" => self.mode = value.to_owned(),
        _ => return Err(invalid("Unknown rotation mode.")),
      },
      _ => {
        let (name, url): (String, String) = serde_json::from_str(value)?;
        let name = name.trim();
        let original = || -> io::Result<String> {
          let path = image(&url)?;
          Ok(uri(
            &path
              .strip_prefix(mirror)
              .map(|p| source.join(p))
              .unwrap_or(path),
          ))
        };
        if action == "rule" {
          if name == "daylight" && self.midnight_rotation {
            self.daylight_date = daylight::today()?;
          }
          let timed = valid_time(name);
          if !timed && !matches!(name, "light" | "dark" | "daylight") {
            return Err(invalid("Use a 24-hour time, e.g. 07:30."));
          }
          if name == "daylight" && !url.is_empty() && daylight::SCENES.contains(&url.as_str()) {
            self.rules.insert(name.to_owned(), url);
          } else if !url.is_empty() {
            self.rules.insert(name.to_owned(), original()?);
          } else if (matches!(name, "light" | "dark") && self.mode == "appearance")
            || (timed
              && self.mode == "time"
              && self.rules.keys().filter(|k| valid_time(k)).count() <= 1)
          {
            return Err(invalid(
              "Switch the rotation mode before removing this image.",
            ));
          } else {
            self.rules.remove(name);
          }
          return Ok(());
        }
        if action == "shuffleAlbum" {
          if !name.is_empty() && !self.albums.contains_key(name) {
            return Err(invalid("Choose an existing collection."));
          }
          self.album = name.to_owned();
          self.favorites_only = false;
          return Ok(());
        }
        if name.is_empty()
          || name.chars().count() > 50
          || matches!(name, "__proto__" | "constructor" | "prototype")
        {
          return Err(invalid("Use a collection name of 1–50 characters."));
        }
        match action {
          "createAlbum" if self.albums.contains_key(name) => {
            return Err(invalid("Collection already exists."))
          }
          "createAlbum" => {
            self.albums.insert(name.to_owned(), vec![]);
          }
          "removeAlbum" if name == self.album => {
            return Err(invalid("Choose another shuffle source first."))
          }
          "removeAlbum" => {
            self.albums.remove(name);
          }
          "membership" => {
            let entries = self
              .albums
              .get_mut(name)
              .ok_or_else(|| invalid("Collection no longer exists."))?;
            let path = original()?;
            if let Some(i) = entries.iter().position(|entry| *entry == path) {
              entries.remove(i);
            } else {
              entries.push(path);
            }
          }
          _ => return Err(invalid("Unknown collection action.")),
        }
      }
    }
    Ok(())
  }
}

pub fn run(args: &[String]) -> io::Result<()> {
  match args {
    [cmd, request] if cmd == "daylight" => daylight::render(request)?,
    [cmd, request] if cmd == "daylightGallery" => daylight::gallery(request, false)?,
    [cmd, request] if cmd == "daylightInspect" => daylight::gallery(request, true)?,
    [cmd, outputs @ ..] if cmd == "lock-frame" => lock_frame::publish(outputs)?,
    [cmd, path, dest, frame] if cmd == "--raster" => {
      let frame = serde_json::from_str::<Option<Frame>>(frame)?;
      println!(
        "{}",
        raster::write(&image(path)?, Path::new(dest), frame.as_ref())?
      );
    }
    [cmd, path, frame] if cmd == "padding" => {
      println!(
        "{}",
        serde_json::from_str::<Frame>(frame)?.preview(&image(path)?)?
      );
    }
    [cmd, urls @ ..] if cmd == "dimensions" => println!("{}", dimensions(urls)?),
    [cmd, ..]
      if matches!(
        cmd.as_str(),
        "choose" | "startup" | "previous" | "random" | "restore"
      ) =>
    {
      println!(
        "{}",
        apply(&args.iter().map(String::as_str).collect::<Vec<_>>())?
      );
    }
    _ => collection::run(args)?,
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn crop_clamps_to_one_pixel_and_tracks_each_axis() {
    let mut frame = Frame {
      width: 80,
      height: 80,
      mode: "crop".into(),
      zoom: 2.,
      x: 1.,
      y: 0.25,
    };
    assert_eq!(frame.crop(160, 80).unwrap(), [40, 40, 120, 10]);
    assert_eq!(frame.crop(1, 1).unwrap(), [1, 1, 0, 0]);
    frame.y = -0.1;
    assert!(frame.crop(160, 80).is_err());
    assert!(size(32768, 32768).is_err());
  }

  #[test]
  fn collection_uses_original_across_mirrors_and_preserves_other_preferences() {
    let mut library: Library = serde_json::from_value(json!({"enabled":true,"bytes":123})).unwrap();
    let mut edit = |action: &str, value: &str| {
      library.edit(
        Path::new("/pictures"),
        Path::new("/cache/copy"),
        action,
        value,
      )
    };
    edit("createAlbum", r#"["Travel",""]"#).unwrap();
    edit(
      "membership",
      r#"["Travel","file:///cache/copy/blue%20sky.jpg"]"#,
    )
    .unwrap();
    edit(
      "membership",
      r#"["Travel","file:///pictures/blue%20sky.jpg"]"#,
    )
    .unwrap();
    edit("shuffleAlbum", r#"["Travel",""]"#).unwrap();
    assert!(edit("removeAlbum", r#"["Travel",""]"#).is_err());
    assert!(library.albums["Travel"].is_empty());
    assert_eq!(library.other["bytes"], 123);
  }

  #[test]
  fn wallpaper_selection_preserves_saved_rules() {
    let mut library = Library::default();
    let source = Path::new("/pictures");
    let mirror = Path::new("/cache");
    library.minutes = 15;
    assert!(library.edit(source, mirror, "applyDaylight", "scene:invalid").is_err());
    assert_ne!(library.mode, "daylight");
    library.edit(source, mirror, "applyDaylight", "scene:anse").unwrap();
    assert_eq!(library.mode, "daylight");
    library.edit(source, mirror, "mode", "still").unwrap();
    assert_eq!(library.minutes, 0);
    assert_eq!(library.rules["daylight"], "scene:anse");
    library.edit(source, mirror, "applyDaylight", "").unwrap();
    assert!(!library.rules.contains_key("daylight"));
  }

  #[test]
  fn active_schedule_always_has_an_image() {
    let mut library = Library::default();
    let mut edit = |action: &str, value: &str| {
      library.edit(Path::new("/pictures"), Path::new("/cache"), action, value)
    };
    assert!(edit("mode", "time").is_err());
    assert!(edit("rule", r#"["23:60","/sky.png"]"#).is_err());
    edit("rule", r#"["00:00","/sky.png"]"#).unwrap();
    edit("mode", "time").unwrap();
    assert!(edit("rule", r#"["00:00",""]"#).is_err());
    assert!(edit("mode", "appearance").is_err());
    assert!(local("file://other/sky.png").is_err());
  }
}
