use super::{
  collection::{mtime, scan, Collection},
  *,
};
use std::{io::Read, os::unix::fs::MetadataExt};

mod fade;

#[derive(Clone, Copy, Default, PartialEq)]
enum Transition {
  #[default]
  Normal,
  Daylight,
  Ambient,
  Instant,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Position {
  #[default]
  Fill,
  Fit,
  Center,
  Stretch,
}
impl Position {
  fn flags(&self) -> (&'static str, &'static str) {
    match self {
      Self::Fill => ("--zoom", "crop"),
      Self::Fit => ("--maximize", "fit"),
      Self::Center => ("--center", "no"),
      Self::Stretch => ("--stretch", "stretch"),
    }
  }
}
#[derive(Default, Serialize, Deserialize, Clone, PartialEq)]
struct Layout {
  position: Position,
  outputs: BTreeMap<String, Position>,
  // Extra sizes of the shared wallpaper, never individual user overrides.
  #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
  native: BTreeMap<String, u8>,
}
#[derive(Serialize, Deserialize)]
struct Previous {
  directory: String,
  layout: Layout,
  sources: BTreeMap<String, String>,
}
#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct History {
  identity: Value,
  previous: Option<Previous>,
  sources: BTreeMap<String, String>,
  recent: Vec<String>,
  frames: BTreeMap<String, BTreeMap<String, Frame>>,
  cycles: BTreeMap<String, HashSet<String>>,
}
struct Store {
  dir: PathBuf,
  shared: PathBuf,
}
pub(super) fn validate_output(name: &str) -> io::Result<()> {
  if name.is_empty()
    || name == "all"
    || name.len() > 128
    || !name
      .bytes()
      .enumerate()
      .all(|(i, b)| b.is_ascii_alphanumeric() || b == b'_' || (i > 0 && b".:-".contains(&b)))
  {
    return Err(invalid("Invalid display name."));
  }
  Ok(())
}

// Resolve only published desktop files. Never use a connector name as a path.
pub(super) fn lock_sources(names: &[String]) -> io::Result<BTreeMap<String, PathBuf>> {
  let store = Store::new()?;
  let layout = store.layout()?;
  let mut sources = BTreeMap::new();
  for name in names.iter().take(32) {
    if validate_output(name).is_err() {
      continue;
    }
    let path = if layout.outputs.contains_key(name) {
      store.file(name)?
    } else if let Some(&slot) = layout.native.get(name) {
      store.native_file(slot)
    } else {
      continue;
    };
    if path.is_file() {
      sources.insert(name.clone(), path);
    }
  }
  Ok(sources)
}

impl Store {
  fn new() -> io::Result<Self> {
    Ok(Self {
      dir: xdg("XDG_DATA_HOME", ".local/share")?.join("wallpaper-displays"),
      shared: home()?.join("wallpaper.png"),
    })
  }
  fn file(&self, name: &str) -> io::Result<PathBuf> {
    if name.is_empty() {
      return Ok(self.shared.clone());
    }
    validate_output(name)?;
    Ok(self.dir.join(format!("{:x}.png", Sha256::digest(name))))
  }
  fn files(&self, layout: &Layout) -> io::Result<BTreeMap<String, PathBuf>> {
    let mut paths = BTreeMap::from([(String::new(), self.shared.clone())]);
    for key in layout.outputs.keys() {
      validate_output(key)?;
      paths.insert(key.clone(), self.file(key)?);
    }
    for &slot in layout.native.values() {
      paths.insert(format!("@{slot}"), self.native_file(slot));
    }
    Ok(paths)
  }
  fn native_file(&self, slot: u8) -> PathBuf {
    self.dir.join(format!("daylight-{slot}.png"))
  }
  fn layout(&self) -> io::Result<Layout> {
    read(&self.dir.join("layout.json"))
  }
  fn identity(&self, layout: &Layout) -> io::Result<Value> {
    let mut stamps = json!({});
    for (name, path) in self.files(layout)? {
      if let Ok(meta) = path.metadata() {
        stamps[name] = json!([meta.ino(), mtime(&meta)])
      }
    }
    Ok(json!([layout, stamps]))
  }
  fn history(&self, layout: &Layout) -> io::Result<History> {
    let mut history: History = read(&self.dir.join("history.json"))?;
    if history.identity != self.identity(layout)? {
      history.previous = None;
      history.sources.clear();
      history.cycles.clear();
    }
    Ok(history)
  }
  fn snapshot(&self, layout: &Layout, dir: &Path) -> io::Result<bool> {
    let mut any = false;
    for path in self.files(layout)?.values() {
      if path.try_exists()? {
        fs::copy(path, dir.join(path.file_name().unwrap()))?;
        any = true;
      }
    }
    Ok(any)
  }
  // Preserve the source snapshot until the compositor and history write both
  // succeed. Each rename takes place on the destination filesystem.
  fn publish(&self, dir: &Path, next: &Layout, old: &Layout) -> io::Result<()> {
    let files = self.files(next)?;
    for path in files.values() {
      let saved = dir.join(path.file_name().unwrap());
      if saved.is_file() {
        let mut temp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
        io::copy(&mut fs::File::open(saved)?, &mut temp)?;
        temp.persist(path).map_err(|e| e.error)?;
      } else {
        remove(path)?
      }
    }
    for (key, path) in self.files(old)? {
      if !files.contains_key(&key) {
        remove(&path)?;
      }
    }
    let layout = self.dir.join("layout.json");
    if next == &Layout::default() {
      remove(&layout)
    } else {
      save(&layout, next)
    }
  }
  fn restore(&self, layout: &Layout, selected: &str, transition: Transition) -> io::Result<()> {
    let mut targets = vec![];
    if layout.outputs.is_empty() && layout.native.is_empty() {
      if self.shared.is_file() {
        targets.push((String::new(), self.shared.clone(), &layout.position))
      }
    } else {
      let screens = monitors()?;
      if !selected.is_empty() && !screens.iter().any(|s| s.name == selected) {
        return Err(invalid("Display disconnected. Select a connected display."));
      }
      for screen in screens {
        if let Some(pos) = layout.outputs.get(&screen.name) {
          let path = self.file(&screen.name)?;
          targets.push((screen.name, path, pos));
        } else if let Some(&slot) = layout.native.get(&screen.name) {
          targets.push((screen.name, self.native_file(slot), &layout.position))
        } else if self.shared.is_file() {
          targets.push((screen.name, self.shared.clone(), &layout.position))
        }
      }
    }
    if targets.is_empty() {
      return Err(invalid(
        "No saved wallpaper. Choose an image or use Shuffle now.",
      ));
    }
    targets.sort_by(|a, b| a.0.cmp(&b.0));
    let mut x = Command::new("xwallpaper");
    for (name, path, pos) in targets {
      if wayland() {
        let mut cmd = Command::new("awww");
        cmd.arg("img").arg(path);
        if !name.is_empty() {
          cmd.args(["--outputs", &name]);
        }
        cmd.args(["--resize", pos.flags().1, "--transition-type"]);
        match transition {
          Transition::Normal => cmd.arg("wipe"),
          Transition::Instant => cmd.arg("none"),
          Transition::Daylight => cmd.args(["fade", "--transition-duration", "3"]),
          Transition::Ambient => cmd.args([
            "fade",
            "--transition-duration",
            "6",
            "--transition-fps",
            "12",
          ]),
        };
        checked(&mut cmd)?;
      } else {
        if !name.is_empty() {
          x.args(["--output", &name]);
        }
        x.arg(pos.flags().0).arg(path);
      }
    }
    if !wayland()
      && (transition != Transition::Ambient
        || fade::apply(&x)
          .inspect_err(|e| eprintln!("X11 fade unavailable: {e}"))
          .is_err())
    {
      checked(&mut x)?;
    }
    Ok(())
  }
}

fn remove(path: &Path) -> io::Result<()> {
  match fs::remove_file(path) {
    Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
    result => result,
  }
}

pub(super) fn report(result: &mut Value, policy: bool) -> io::Result<()> {
  let store = Store::new()?;
  let layout = store.layout()?;
  result["layout"] = json!(layout);
  if policy {
    return Ok(());
  }
  let history = store.history(&layout)?;
  result["frames"] = json!(history.frames);
  result["sources"] = json!(history.sources);
  result["recent"] = json!(history.recent);
  result["canUndo"] = json!(history.previous.is_some());
  let mut previews = json!({});
  for (name, path) in store.files(&layout)? {
    if !name.starts_with('@') && path.is_file() {
      previews[name] = json!(uri(&path))
    }
  }
  for (name, slot) in &layout.native {
    previews[name] = json!(uri(&store.native_file(*slot)));
  }
  result["previews"] = previews;
  Ok(())
}

fn wayland() -> bool {
  env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland")
}
fn hypr(action: &str) -> io::Result<Value> {
  if env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some() {
    return crate::hypr::json(action, 5);
  }
  Ok(serde_json::from_str(&checked(
    Command::new("hyprctl").args(["-j", action]),
  )?)?)
}
pub fn fullscreen() -> io::Result<bool> {
  if wayland() {
    return Ok(hypr("clients")?.as_array().into_iter().flatten().any(|c| {
      matches!(c["fullscreen"].as_u64(), Some(2 | 3))
        && c["mapped"] != false
        && c["hidden"] != true
        && c["focusHistoryID"] == 0
    }));
  }
  fn active(node: &Value) -> bool {
    (node["focused"] == true && node["fullscreen_mode"].as_i64().unwrap_or(0) != 0)
      || ["nodes", "floating_nodes"]
        .iter()
        .any(|k| node[*k].as_array().into_iter().flatten().any(active))
  }
  if env::var_os("I3SOCK").is_some_and(|path| !path.is_empty()) {
    if let Ok(tree) = crate::i3::i3_request(4, "").and_then(|mut s| crate::i3::i3_reply(&mut s, 4))
    {
      if tree["nodes"].is_array() {
        return Ok(active(&tree));
      }
    }
  }
  Ok(active(&serde_json::from_str(&checked(
    Command::new("i3-msg").args(["-t", "get_tree"]),
  )?)?))
}
struct Monitor {
  name: String,
  primary: bool,
  size: Option<(u32, u32)>,
}
pub(super) fn native_sizes() -> BTreeMap<String, (u32, u32)> {
  monitors()
    .unwrap_or_default()
    .into_iter()
    .filter_map(|m| Some((m.name, m.size?)))
    .collect()
}
fn monitors() -> io::Result<Vec<Monitor>> {
  if wayland() {
    let data = hypr("monitors")?;
    return Ok(
      data
        .as_array()
        .ok_or_else(|| invalid("Invalid monitor data."))?
        .iter()
        .map(|s| {
          let size = s["width"].as_u64().zip(s["height"].as_u64()).map(|(w, h)| {
            if s["transform"].as_u64().unwrap_or(0) % 2 == 1 {
              (h as u32, w as u32)
            } else {
              (w as u32, h as u32)
            }
          });
          Monitor {
            name: s["name"].as_str().unwrap_or_default().to_owned(),
            primary: s["focused"] == true,
            size,
          }
        })
        .collect(),
    );
  }
  if let Some(outputs) = crate::randr::query(crate::randr::Read::Screens) {
    return Ok(
      outputs
        .into_iter()
        .filter_map(|s| {
          let (w, h, _, _) = s.geometry?;
          Some(Monitor {
            name: s.name,
            primary: s.primary,
            size: Some((w, h)),
          })
        })
        .collect(),
    );
  }
  let raw = checked(Command::new("xrandr").arg("--current"))?;
  Ok(
    raw
      .lines()
      .filter_map(|line| {
        let mut parts = line.split_whitespace();
        let name = parts.next()?.to_owned();
        if parts.next()? != "connected" {
          return None;
        }
        let first = parts.next()?;
        let primary = first == "primary";
        let geometry = if primary { parts.next()? } else { first };
        let (w, h) = geometry.split(['+', '-']).next()?.split_once('x')?;
        Some(Monitor {
          name,
          primary,
          size: Some((w.parse().ok()?, h.parse().ok()?)),
        })
      })
      .collect(),
  )
}

#[derive(Default)]
struct Request<'a> {
  action: &'a str,
  path: &'a str,
  output: &'a str,
  collection: Option<&'a str>,
  position: Option<Position>,
  frame: Option<Frame>,
  span: Option<Vec<Screen>>,
  crop: Option<(&'a str, &'a str)>,
  remember: bool,
  scheduled: bool,
  transition: Transition,
  native: BTreeMap<String, u8>,
}
impl<'a> Request<'a> {
  fn parse(args: &[&'a str]) -> io::Result<Self> {
    let mut args = args.iter().copied();
    let mut next = || {
      args
        .next()
        .ok_or_else(|| invalid("Missing wallpaper argument."))
    };
    let mut r = Self {
      action: next()?,
      ..Self::default()
    };
    while let Ok(arg) = next() {
      match arg {
        "--remember" => r.remember = true,
        "--scheduled" => r.scheduled = true,
        "--native-frames" => r.native = serde_json::from_str(next()?)?,
        "--ambient" => r.transition = Transition::Ambient,
        "--no-transition" => r.transition = Transition::Instant,
        "--skip-fullscreen" => (),
        "--position" => r.position = Some(serde_json::from_value(json!(next()?))?),
        "--frame" => r.frame = Some(serde_json::from_str(next()?)?),
        "--span" => r.span = Some(serde_json::from_str(next()?)?),
        "--collection" => r.collection = Some(next()?),
        "--crop" => r.crop = Some((next()?, next()?)),
        "--output" => {
          r.output = next()?;
          validate_output(r.output)?;
        }
        path if r.path.is_empty() && !path.starts_with("--") => r.path = path,
        _ => return Err(invalid("Unknown wallpaper argument.")),
      }
    }
    if !matches!(
      r.action,
      "choose" | "restore" | "random" | "previous" | "startup"
    ) {
      return Err(invalid("Invalid wallpaper action."));
    }
    Ok(r)
  }
}

fn same(a: &Path, b: &Path) -> io::Result<bool> {
  if !b.is_file() || a.metadata()?.len() != b.metadata()?.len() {
    return Ok(false);
  }
  let (mut left, mut right) = (fs::File::open(a)?, fs::File::open(b)?);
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
fn copy(from: &mut impl Read, to: &mut impl Write, shuffle: bool) -> io::Result<bool> {
  let mut buf = [0; 65536];
  loop {
    match from.read(&mut buf) {
      Ok(0) => return Ok(true),
      Ok(n) => to.write_all(&buf[..n])?,
      Err(e) if shuffle && e.raw_os_error() == Some(libc::EIO) => return Ok(false),
      Err(e) => return Err(e),
    }
  }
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

fn prepare(
  path: &Path,
  dest: &Path,
  frame: Option<&Frame>,
  crop: Option<(&str, &str)>,
  shuffle: bool,
) -> io::Result<bool> {
  if let Some(frame) = frame {
    frame.render(path, dest)?;
  } else if let Some((geometry, gravity)) = crop {
    let valid = |s: &str| {
      !s.is_empty() && s.len() <= 5 && !s.starts_with('0') && s.bytes().all(|b| b.is_ascii_digit())
    };
    if !geometry
      .split_once('x')
      .is_some_and(|(w, h)| valid(w) && valid(h))
      || !matches!(gravity, "NorthWest" | "Center" | "SouthEast")
    {
      return Err(invalid("Invalid wallpaper crop."));
    }
    checked(Command::new("magick").args([
      &format!("{}[0]", path.canonicalize()?.display()),
      "-auto-orient",
      "-resize",
      &format!("{geometry}^"),
      "-gravity",
      gravity,
      "-extent",
      geometry,
      &format!("png:{}", dest.display()),
    ]))?;
  } else {
    let mut file = match fs::File::open(path) {
      Err(e) if shuffle && e.raw_os_error() == Some(libc::EIO) => return Ok(false),
      result => result?,
    };
    return copy(&mut file, &mut fs::File::create(dest)?, shuffle);
  }
  Ok(true)
}

fn select(
  r: &Request,
  c: &Collection,
  h: &mut History,
  dest: &Path,
  current: &Path,
) -> io::Result<PathBuf> {
  let original = |p: &Path| uri(&c.original(p));
  if r.action == "choose" {
    let path = if Path::new(r.path).is_relative()
      && !r.path.starts_with("file:")
      && !r.path.starts_with("~/")
    {
      env::current_dir()?.join(r.path)
    } else {
      image(r.path)?
    };
    if !supported(&path) || !path.is_file() {
      return Err(invalid("Choose a supported image file"));
    }
    let key = original(&path);
    let frame = if r.scheduled {
      h.frames.get(&key).and_then(|f| f.get(r.output))
    } else {
      r.frame.as_ref()
    };
    prepare(&path, dest, frame, r.crop, false)?;
    if !r.scheduled {
      if let Some(frame) = &r.frame {
        h.frames
          .entry(key)
          .or_default()
          .insert(r.output.into(), frame.clone());
      } else if let Some(frames) = h.frames.get_mut(&key) {
        frames.remove(r.output);
        if frames.is_empty() {
          h.frames.remove(&key);
        }
      }
    }
    return Ok(path);
  }
  let root = if r.path.is_empty() {
    c.source.clone()
  } else if r.path.starts_with("file:") || r.path.starts_with("~/") {
    local(r.path)?
  } else {
    env::current_dir()?.join(r.path)
  };
  let key = format!(
    "{}:{}",
    c.mirror.file_name().unwrap().to_string_lossy(),
    r.output
  );
  let mut seen = HashSet::new();
  let mut paths = if let Some(folder) = r.collection {
    if folder != c.folder || folder.is_empty() || !(root == c.source || root == c.mirror) {
      return Err(invalid("Wallpaper folder changed. Try again."));
    }
    let state = c.read()?;
    let paths = c.candidates(&state, root == c.mirror)?;
    if state.other.get("avoidRepeats") != Some(&Value::Bool(false)) {
      seen = h.cycles.remove(&key).unwrap_or_default();
      if let Some(url) = h.sources.get(r.output) {
        seen.insert(original(&local(url)?));
      }
      let available: HashSet<_> = paths.iter().map(|p| original(p)).collect();
      seen.retain(|p| available.contains(p));
    }
    paths
  } else {
    if !root.is_dir() {
      return Err(invalid("Wallpaper folder does not exist"));
    }
    scan(&root, false)?
  };
  if paths.is_empty() {
    return Err(invalid("No supported images in wallpaper folder"));
  }
  fastrand::shuffle(&mut paths);
  if let Some((w, h)) = monitors().ok().and_then(|v| {
    v.into_iter()
      .max_by_key(|s| {
        if r.output.is_empty() {
          s.primary
        } else {
          s.name == r.output
        }
      })?
      .size
  }) {
    paths.sort_by_cached_key(|p| {
      !imagesize::size(p).is_ok_and(|s| {
        let ratio = s.width as f64 * h as f64 / (s.height as f64 * w as f64);
        s.width >= w as usize && s.height >= h as usize && (0.85..=1. / 0.85).contains(&ratio)
      })
    });
  }
  for repeat in [false, true] {
    for path in &paths {
      let url = original(path);
      if seen.contains(&url) != repeat {
        continue;
      }
      let frame = h
        .frames
        .get(&url)
        .filter(|_| r.collection.is_some())
        .and_then(|f| f.get(r.output));
      if !prepare(path, dest, frame, None, true)? || same(dest, current)? {
        continue;
      }
      if r.collection.is_some() {
        if repeat {
          seen.clear()
        }
        seen.insert(url);
        h.cycles.insert(key, seen);
      }
      return Ok(path.clone());
    }
  }
  Err(invalid("No different wallpaper found in wallpaper folder"))
}

pub fn apply(args: &[&str]) -> io::Result<String> {
  let r = Request::parse(args)?;
  let store = Store::new()?;
  let _guard = lock(&store.dir.join("lock"))?;
  let c = Collection::load()?;
  let old = store.layout()?;
  if r.action == "restore" || r.action == "startup" && !c.random_login {
    store.restore(&old, "", Transition::Normal)?;
    return Ok(store.shared.display().to_string());
  }
  let mut history = store.history(&old)?;
  let original_identity = store.identity(&old)?;
  let before = history.sources.clone();
  let backup = tempfile::Builder::new()
    .prefix("snapshot-")
    .tempdir_in(&store.dir)?;
  let any = store.snapshot(&old, backup.path())?;
  let stage = tempfile::tempdir_in(&store.dir)?;
  let mut directory = stage.path().to_owned();
  let mut next = old.clone();
  let mut selected = store.shared.clone();
  if r.action == "previous" {
    let prev = history
      .previous
      .take()
      .ok_or_else(|| invalid("The saved wallpaper changed. No previous layout available."))?;
    if !prev.directory.starts_with("snapshot-") || prev.directory.contains('/') {
      return Err(invalid("Invalid snapshot"));
    }
    directory = store.dir.join(prev.directory);
    if !directory.is_dir() {
      return Err(invalid("Missing snapshot"));
    }
    next = prev.layout;
    history.sources = prev.sources;
  } else {
    if let Some(span) = r.span {
      if r.action != "choose" || !r.output.is_empty() {
        return Err(invalid("Choose an image for all displays."));
      }
      selected = image(r.path)?;
      next = Layout::default();
      for s in &span {
        validate_output(&s.name)?;
        next.outputs.insert(s.name.clone(), Position::Fill);
      }
      let connected = || -> io::Result<()> {
        let names: HashSet<_> = monitors()?.into_iter().map(|s| s.name).collect();
        if names != next.outputs.keys().cloned().collect() {
          return Err(invalid(
            "Display configuration changed. Review the panorama again.",
          ));
        }
        Ok(())
      };
      connected()?;
      panorama(
        &selected,
        r.frame.ok_or_else(|| invalid("Missing frame"))?,
        span,
        &directory,
      )?;
      connected()?;
      history.sources = store
        .files(&next)?
        .into_keys()
        .map(|k| (k, uri(&selected)))
        .collect();
    } else {
      if !r.output.is_empty() {
        next.native.remove(r.output);
        next
          .outputs
          .insert(r.output.into(), r.position.clone().unwrap_or_default());
      } else if let Some(pos) = &r.position {
        next = Layout {
          position: pos.clone(),
          ..Default::default()
        };
        history.sources.clear();
      }
      let current = store.file(r.output)?;
      if r.output.is_empty() {
        next.native.clear();
      }
      for path in store.files(&next)?.values() {
        if path != &current && path.is_file() {
          fs::copy(path, directory.join(path.file_name().unwrap()))?;
        }
      }
      selected = select(
        &r,
        &c,
        &mut history,
        &directory.join(current.file_name().unwrap()),
        &current,
      )?;
      if !r.native.is_empty() {
        let cache = xdg("XDG_CACHE_HOME", ".cache")?.join("qs-daylight");
        if !r.scheduled
          || !r.output.is_empty()
          || selected != cache.join("frame.png")
          || r.native.len() > 32
        {
          return Err(invalid("Invalid daylight display assignment."));
        }
        for (name, &slot) in &r.native {
          validate_output(name)?;
          if slot == 0 || slot >= 32 || next.outputs.contains_key(name) {
            return Err(invalid(
              "Display settings changed. Refresh daylight wallpapers.",
            ));
          }
          let dest = directory.join(store.native_file(slot).file_name().unwrap());
          if !dest.exists() {
            fs::copy(cache.join(format!("frame-{slot}.png")), dest)?;
          }
        }
        next.native = r.native.clone();
      }
      history.sources.insert(r.output.into(), uri(&selected));
    }
    let url = uri(&selected);
    history.recent.retain(|u| u != &url);
    history.recent.insert(0, url);
    history.recent.truncate(20);
  }
  let keep = any && (r.remember || r.action == "previous");
  let file = store.dir.join("history.json");
  let commit = || -> io::Result<()> {
    store.publish(&directory, &next, &old)?;
    let transition = if r.scheduled && selected.ends_with("qs-daylight/frame.png") {
      match r.transition {
        Transition::Normal => Transition::Daylight,
        other => other,
      }
    } else {
      Transition::Normal
    };
    store.restore(&next, r.output, transition)?;
    history.identity = store.identity(&next)?;
    history.previous = keep.then(|| Previous {
      directory: backup
        .path()
        .file_name()
        .unwrap()
        .to_string_lossy()
        .into_owned(),
      layout: old.clone(),
      sources: before,
    });
    save(&file, &history)
  };
  if let Err(err) = commit() {
    if let Err(rollback) = store.publish(backup.path(), &old, &next) {
      let saved = backup.keep();
      return Err(io::Error::other(format!(
        "{err}; rollback failed: {rollback}. Saved copies: {}",
        saved.display()
      )));
    }
    if any {
      let _ = store.restore(&old, "", Transition::Normal);
    }
    if file.is_file() {
      let mut prior: History = read(&file)?;
      if prior.identity == original_identity {
        prior.identity = store.identity(&old)?;
        save(&file, &prior)?;
      }
    }
    return Err(err);
  }
  if keep {
    let _ = backup.keep();
  }
  for entry in fs::read_dir(&store.dir)?.flatten() {
    let name = entry.file_name();
    if name.to_string_lossy().starts_with("snapshot-")
      && !history
        .previous
        .as_ref()
        .is_some_and(|p| name == p.directory.as_str())
    {
      let _ = fs::remove_dir_all(entry.path());
    }
  }
  Ok(selected.display().to_string())
}
