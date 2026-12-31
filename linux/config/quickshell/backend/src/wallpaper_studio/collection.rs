use super::*;
use std::{
  os::unix::fs::MetadataExt,
  time::{SystemTime, UNIX_EPOCH},
};

pub(super) struct Collection {
  pub folder: String,
  pub source: PathBuf,
  pub mirror: PathBuf,
  pub random_login: bool,
}

impl Collection {
  pub fn load() -> io::Result<Self> {
    let prefs = env::var_os("DOTFILES_PREFERENCES")
      .map(PathBuf::from)
      .unwrap_or(home()?.join("dotfiles/linux/config/system-settings/preferences.json"));
    let data: Value = serde_json::from_slice(&fs::read(prefs)?)?;
    let folder = data["wallpaper"]["folder"]
      .as_str()
      .ok_or_else(|| invalid("Missing wallpaper folder setting."))?
      .to_owned();
    let source = if folder.is_empty() {
      home()?.join(".wallpaper-unconfigured")
    } else {
      local(&folder)?
    };
    let hash = Sha256::digest(source.as_os_str().as_bytes());
    let mirror = xdg("XDG_DATA_HOME", ".local/share")?
      .join("wallpaper-mirror")
      .join(format!("{hash:x}"));
    Ok(Self {
      folder,
      source,
      mirror,
      random_login: data["wallpaper"]["startupMode"] == "random",
    })
  }
  pub fn original(&self, path: &Path) -> PathBuf {
    path
      .strip_prefix(&self.mirror)
      .map(|p| self.source.join(p))
      .unwrap_or_else(|_| path.to_owned())
  }
  pub fn resolve(&self, url: &str, offline: bool) -> io::Result<PathBuf> {
    let path = self.original(&local(url)?);
    if offline {
      if let Ok(p) = path.strip_prefix(&self.source) {
        return Ok(self.mirror.join(p));
      }
    }
    Ok(path)
  }
  pub fn read(&self) -> io::Result<Library> {
    let path = self.mirror.with_extension("json");
    let mut state = if path.try_exists()? {
      read::<Library>(&path)?
    } else {
      Library {
        enabled: self.source.starts_with(home()?.join("SeaDrive")),
        ..Library::default()
      }
    };
    for entries in [&mut state.favorites, &mut state.excluded] {
      let mut seen = HashSet::new();
      for url in entries.iter_mut() {
        *url = uri(&self.original(&local(url)?))
      }
      entries.retain(|url| seen.insert(url.clone()));
    }
    Ok(state)
  }
  fn roots(&self, state: &Library, offline: bool) -> io::Result<Vec<PathBuf>> {
    if self.folder.is_empty() {
      return Err(invalid("Choose a wallpaper folder first."));
    }
    let mut roots = vec![if offline {
      self.mirror.clone()
    } else {
      self.source.clone()
    }];
    for url in &state.folders {
      roots.push(local(url)?)
    }
    Ok(roots)
  }
  pub fn candidates(&self, state: &Library, offline: bool) -> io::Result<Vec<PathBuf>> {
    let urls = if !state.album.is_empty() {
      Some(
        state
          .albums
          .get(&state.album)
          .ok_or_else(|| invalid("Collection no longer exists."))?,
      )
    } else if state.favorites_only {
      Some(&state.favorites)
    } else {
      None
    };
    let mut items = Vec::new();
    if let Some(urls) = urls {
      for url in urls {
        let path = self.resolve(url, offline)?;
        if supported(&path) && path.is_file() {
          items.push(path)
        }
      }
    } else {
      for root in self.roots(state, offline)? {
        if root.is_dir() {
          items.extend(scan(&root, false)?)
        }
      }
    }
    let blocked: HashSet<_> = state.excluded.iter().collect();
    items.retain(|p| !blocked.contains(&uri(&self.original(p))));
    if items.is_empty() {
      return Err(invalid(if state.favorites_only {
        "No eligible favorites."
      } else {
        "No eligible wallpapers."
      }));
    }
    Ok(items)
  }

  fn browse(&self, state: &Library, offline: bool, picker: bool) -> io::Result<Value> {
    let mut rows = vec![];
    let mut errors = vec![];
    for root in self.roots(state, offline)? {
      let paths = match scan(&root, false) {
        Ok(paths) => paths,
        Err(e) => {
          errors.push(format!("{}: {e}", root.display()));
          continue;
        }
      };
      for path in paths {
        let url = uri(&path);
        if picker {
          let parent = path.parent().unwrap();
          let detail = if parent == root {
            root.file_name().unwrap_or_default().to_string_lossy()
          } else {
            parent
              .strip_prefix(&root)
              .unwrap()
              .as_os_str()
              .to_string_lossy()
          };
          rows.push(json!({"name":path.file_name().unwrap().to_string_lossy(),"detail":detail,"thumbnail":url}));
        } else if let Ok(meta) = path.metadata() {
          rows.push(json!({"url":url,"modified":mtime(&meta)/1_000_000}));
        }
      }
    }
    let error = errors.join("\n");
    if !error.is_empty() && rows.is_empty() {
      return Err(io::Error::other(error));
    }
    if picker {
      rows.sort_by_cached_key(|r| (r["detail"].to_string(), r["name"].to_string()));
      return Ok(Value::Array(rows));
    }
    rows.sort_by_cached_key(|r| r["url"].as_str().unwrap().to_lowercase());
    Ok(json!({"rows":rows,"error":error}))
  }
  fn report(&self, state: &Library, policy: bool, summary: bool) -> io::Result<Value> {
    let mut result = serde_json::to_value(state)?;
    result["daylightScenes"] = json!(daylight::SCENES);
    result["landscapeCollections"] = json!(daylight::COLLECTIONS);
    let cached = self.mirror.is_dir();
    let offline = state.enabled && cached;
    result["source"] = json!(uri(&self.source));
    result["mirror"] = json!(uri(&self.mirror));
    if cached && (!policy || offline) {
      result["url"] = result["mirror"].clone()
    }
    display::report(&mut result, policy)?;
    if policy {
      return Ok(result);
    }
    if cached && !summary {
      let mut images: Vec<_> = scan(&self.mirror, false)?
        .iter()
        .map(|path| uri(path))
        .collect();
      images.sort();
      result["images"] = json!(images);
    }
    for key in ["favorites", "excluded", "recent"] {
      let mut seen = HashSet::new();
      let mut entries = vec![];
      for value in result[key].as_array().into_iter().flatten() {
        if let Some(url) = value.as_str() {
          let resolved = uri(&self.resolve(url, offline)?);
          if seen.insert(resolved.clone()) {
            entries.push(resolved)
          }
        }
      }
      result[key] = json!(entries);
    }
    if let Some(sources) = result["sources"].as_object_mut() {
      for value in sources.values_mut() {
        if let Some(url) = value.as_str() {
          *value = json!(uri(&self.resolve(url, offline)?))
        }
      }
    }
    Ok(result)
  }
  fn update(&self, state: &mut Library, action: &str, value: &str) -> io::Result<()> {
    let flag = || match value {
      "1" => Ok(true),
      "0" => Ok(false),
      _ => Err(invalid("Expected an on/off setting.")),
    };
    let interval = |i| {
      if matches!(i, 0 | 5 | 15 | 30 | 60 | 180 | 1440) {
        Ok(i)
      } else {
        Err(invalid("Unsupported shuffle interval."))
      }
    };
    match action {
      "clear" => {
        if self.mirror.is_dir() {
          fs::remove_dir_all(&self.mirror)?
        }
        for key in ["count", "bytes", "updated", "error"] {
          state.other.remove(key);
        }
      }
      "sync" | "refresh" => mirror::sync(self, state, action == "sync")?,
      "enabled" => state.enabled = flag()?,
      "midnightRotation" => {
        state.midnight_rotation = flag()?;
        state.daylight_date = daylight::today()?;
      }
      "advanceDaylight" => daylight::advance(state, daylight::today()?, value),
      "landscapeShuffle" => state.landscape_shuffle = flag()?,
      "landscapeWeather" => state.landscape_weather = flag()?,
      "landscapeCollection" => {
        if !value.is_empty() && !daylight::COLLECTIONS.iter().any(|(name,_)|*name==value) {
          return Err(invalid("Unknown landscape collection."));
        }
        state.landscape_collection = value.into();
        daylight::validate_pool(state)?;
      }
      "landscapeFavoritesOnly" => {
        state.landscape_favorites_only = flag()?;
        daylight::validate_pool(state)?;
      }
      "landscapeChoice" => {
        let (id, choice): (String, String) = serde_json::from_str(value)?;
        if !daylight::SCENES.contains(&id.as_str()) {
          return Err(invalid("Unknown landscape."));
        }
        match choice.as_str() {
          "include" => { state.landscape_choices.remove(&id); }
          "favorite" | "exclude" => { state.landscape_choices.insert(id, choice); }
          _ => return Err(invalid("Unknown landscape choice.")),
        }
        daylight::validate_pool(state)?;
      }
      "minutes" => state.minutes = interval(value.parse().map_err(io::Error::other)?)?,
      "limit" => {
        state.limit = value
          .parse::<u64>()
          .ok()
          .filter(|v| matches!(v, 0 | 256 | 1024 | 4096 | 16384))
          .ok_or_else(|| invalid("Unsupported storage limit."))?
      }
      "pause" => {
        state
          .other
          .insert("pausedUntil".into(), json!(pause(value)?));
      }
      "favoritesOnly" => {
        state.favorites_only = flag()?;
        state.album.clear();
      }
      "pauseBattery" | "pauseFullscreen" | "avoidRepeats" | "dynamicWeather" | "seasonalVariation" | "ambientTransitions" => {
        state.other.insert(action.into(), json!(flag()?));
      }
      "interval" => {
        let (name, minutes): (String, u32) = serde_json::from_str(value)?;
        display::validate_output(&name)?;
        if minutes == 0 {
          state.intervals.remove(&name);
        } else {
          state.intervals.insert(name, interval(minutes)?);
        }
      }
      "favorite" | "exclude" => {
        let entry = uri(&self.original(&image(value)?));
        let entries = if action == "favorite" {
          &mut state.favorites
        } else {
          &mut state.excluded
        };
        if let Some(pos) = entries.iter().position(|e| e == &entry) {
          entries.remove(pos);
        } else {
          entries.push(entry)
        }
      }
      _ => state.edit(&self.source, &self.mirror, action, value)?,
    }
    Ok(())
  }
}

pub(super) fn scan(root: &Path, strict: bool) -> io::Result<Vec<PathBuf>> {
  let mut paths = vec![];
  let mut dirs = vec![root.to_owned()];
  while let Some(dir) = dirs.pop() {
    for item in fs::read_dir(dir)? {
      let item = item?;
      let kind = item.file_type()?;
      let path = item.path();
      if kind.is_dir() {
        dirs.push(path)
      } else if supported(&path)
        && (kind.is_file() || (!strict && kind.is_symlink() && path.is_file()))
      {
        paths.push(path)
      }
    }
  }
  Ok(paths)
}

pub(super) fn mtime(meta: &fs::Metadata) -> i64 {
  meta.mtime() * 1_000_000_000 + meta.mtime_nsec()
}
pub(super) fn now() -> u64 {
  SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .unwrap_or_default()
    .as_secs()
}

fn pause(value: &str) -> io::Result<i64> {
  use gio::glib::DateTime;
  match value {
    "hour" => Ok(now() as i64 + 3600),
    "indefinite" => Ok(-1),
    "resume" => Ok(0),
    "tomorrow" => {
      let t = DateTime::now_local()
        .and_then(|d| d.add_days(1))
        .map_err(io::Error::other)?;
      Ok(
        DateTime::from_local(t.year(), t.month(), t.day_of_month(), 0, 0, 0.)
          .map_err(io::Error::other)?
          .to_unix(),
      )
    }
    _ => Err(invalid("Unsupported pause duration.")),
  }
}

pub(super) fn run(args: &[String]) -> io::Result<()> {
  let action = args
    .first()
    .ok_or_else(|| invalid("Missing wallpaper action."))?
    .as_str();
  let collection = Collection::load()?;
  if args.get(1).is_some_and(|arg| arg != &collection.folder) {
    return Err(invalid("Wallpaper folder changed. Try again."));
  }
  let value = args.get(2).map(String::as_str).unwrap_or_default();
  let summary = args.iter().skip(2).any(|arg| arg == "--summary");
  if action == "thumbnails" {
    return mirror::thumbnails(args.get(2..).unwrap_or_default());
  }
  let read_only = matches!(action, "path" | "policy" | "status" | "catalog" | "browse");
  let _guard = if read_only {
    None
  } else {
    Some(lock(&collection.mirror.with_extension("lock"))?)
  };
  let mut state = collection.read()?;
  if matches!(action, "path" | "refresh") && (!state.enabled || !collection.random_login) {
    return Ok(());
  }
  let result = match action {
    "path" => {
      if collection.mirror.is_dir() {
        println!("{}", collection.mirror.display())
      }
      return Ok(());
    }
    "catalog" => collection.browse(&state, state.enabled && collection.mirror.is_dir(), true)?,
    "browse" => collection.browse(&state, value == "offline", false)?,
    "status" | "policy" => collection.report(&state, action == "policy", summary)?,
    _ => {
      let config = collection.mirror.with_extension("json");
      if let Err(e) = collection.update(&mut state, action, value) {
        if matches!(action, "sync" | "refresh") {
          state.other.insert("error".into(), json!(e.to_string()));
          save(&config, &state)?
        }
        return Err(e);
      }
      save(&config, &state)?;
      if action == "refresh" {
        return Ok(());
      }
      collection.report(&state, false, summary)?
    }
  };
  println!("{result}");
  Ok(())
}
