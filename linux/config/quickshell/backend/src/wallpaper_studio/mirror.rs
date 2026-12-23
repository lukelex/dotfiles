use super::{
  collection::{mtime, now, scan, Collection},
  *,
};
use rustix::fs::{renameat_with, RenameFlags, CWD};
use std::time::{Duration, Instant, SystemTime};

const DAY: u64 = 86_400;

pub(super) fn sync(c: &Collection, state: &mut Library, manual: bool) -> io::Result<()> {
  if !state.enabled {
    return Err(invalid("Enable offline storage first."));
  }
  let prefix = format!(".{}-", c.mirror.file_name().unwrap().to_string_lossy());
  let parent = c.mirror.parent().unwrap();
  // A killed sync can leave a staging tree. The per-folder lock excludes a
  // second writer and the prefix distinguishes this source from its siblings.
  for entry in fs::read_dir(parent)? {
    let entry = entry?;
    if entry.file_name().to_string_lossy().starts_with(&prefix) && entry.file_type()?.is_dir() {
      fs::remove_dir_all(entry.path())?;
    }
  }
  let deadline = Instant::now() + Duration::from_secs(175);
  for delay in [0, 1, 2, 4, 8, 15, 30] {
    std::thread::sleep(Duration::from_secs(delay));
    match refresh(c, &prefix, state.limit * 1024 * 1024, manual, deadline) {
      Ok((count, bytes)) => {
        state.other.insert("count".into(), json!(count));
        state.other.insert("bytes".into(), json!(bytes));
        state.other.insert("updated".into(), json!(now()));
        state.other.remove("error");
        return Ok(());
      }
      Err(e)
        if manual
          || delay == 30
          || matches!(
            e.kind(),
            io::ErrorKind::InvalidInput | io::ErrorKind::TimedOut
          ) =>
      {
        return Err(e)
      }
      Err(_) => continue,
    }
  }
  unreachable!()
}

fn refresh(
  c: &Collection,
  prefix: &str,
  limit: u64,
  manual: bool,
  deadline: Instant,
) -> io::Result<(usize, u64)> {
  let parent = c.mirror.parent().unwrap();
  if parent.canonicalize()?.starts_with(c.source.canonicalize()?) {
    return Err(invalid(
      "Choose a folder outside the offline storage directory.",
    ));
  }
  let checked = fs::metadata(&c.mirror)
    .and_then(|m| m.modified())
    .ok()
    .filter(|t| t.elapsed().unwrap_or_default().as_secs() < 7 * DAY);
  let tmp = tempfile::Builder::new().prefix(prefix).tempdir_in(parent)?;
  let stage = tmp.path().join("images");
  let paths = scan(&c.source, true)?;
  if paths.is_empty() {
    return Err(io::Error::other("No wallpapers available"));
  }
  let mut total = 0u64;
  let mut last = None;
  for (index, path) in paths.iter().enumerate() {
    if Instant::now() >= deadline {
      return Err(io::Error::new(
        io::ErrorKind::TimedOut,
        "Wallpaper refresh timed out.",
      ));
    }
    let relative = path.strip_prefix(&c.source).unwrap();
    let target = stage.join(relative);
    let old = c.mirror.join(relative);
    let info = path.metadata()?;
    if info.len() == 0 {
      return Err(io::Error::other(
        "Empty wallpaper; keeping the last complete collection",
      ));
    }
    total = total.saturating_add(info.len());
    if limit != 0 && total > limit {
      return Err(invalid("Collection exceeds the offline storage limit. Increase the limit or choose a smaller folder."));
    }
    ensure(target.parent().unwrap())?;
    if checked.is_some()
      && old
        .symlink_metadata()
        .is_ok_and(|m| m.is_file() && m.len() == info.len() && mtime(&m) == mtime(&info))
    {
      fs::hard_link(old, target)?;
    } else {
      let mut dest = fs::File::create(&target)?;
      let mut source = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)?;
      if io::copy(&mut source, &mut dest)? != info.len() || mtime(&path.metadata()?) != mtime(&info)
      {
        return Err(io::Error::other("Incomplete wallpaper download"));
      }
      dest.set_modified(info.modified()?)?;
    }
    if manual && last.map_or(true, |t: Instant| t.elapsed() >= Duration::from_millis(250)) {
      println!("{}", json!({"progress":index+1,"bytes":total}));
      last = Some(Instant::now());
    }
  }
  fs::File::open(&stage)?.set_modified(checked.unwrap_or_else(SystemTime::now))?;
  if c.mirror.exists() {
    renameat_with(CWD, &stage, CWD, &c.mirror, RenameFlags::EXCHANGE)?;
  } else {
    fs::rename(stage, &c.mirror)?
  }
  Ok((paths.len(), total))
}

fn thumbnail(path: &Path, cache: &Path) -> io::Result<(String, String)> {
  let info = path.metadata()?;
  let key = Sha256::new()
    .chain_update(path.as_os_str().as_bytes())
    .chain_update(format!(":{}:{}", info.len(), mtime(&info)))
    .finalize();
  let dest = cache.join(format!("{key:x}.jpg"));
  let meta = dest.with_extension("json");
  if dest.is_file() && meta.is_file() {
    if let Ok(size) = read::<String>(&meta) {
      return Ok((uri(&dest), size));
    }
  }
  let tmp = tempfile::NamedTempFile::new_in(cache)?;
  let deadline = Instant::now() + Duration::from_secs(5);
  let size = match raster::attempt(path, tmp.path(), None, deadline)? {
    Some(size) => size,
    None => magick_thumbnail(path, tmp.path(), deadline)?,
  };
  save(&meta, &size)?;
  tmp.persist(&dest).map_err(|e| e.error)?;
  Ok((uri(&dest), size))
}

fn magick_thumbnail(path: &Path, target: &Path, deadline: Instant) -> io::Result<String> {
  let out = query::run_until(
    Command::new("magick").args([
      "-limit",
      "thread",
      "1",
      "-limit",
      "memory",
      "96MiB",
      "-limit",
      "disk",
      "256MiB",
      &format!("{}[0]", path.display()),
      "-auto-orient",
      "-print",
      "%w × %h",
      "-thumbnail",
      "320x200>",
      "-strip",
      "-quality",
      "82",
      &format!("jpg:{}", target.display()),
    ]),
    deadline,
    None,
  )?;
  if !out.status.success() {
    return Err(invalid("Preview unavailable."));
  }
  Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

pub(super) fn thumbnails(urls: &[String]) -> io::Result<()> {
  let cache = xdg("XDG_CACHE_HOME", ".cache")?.join("quickshell/wallpapers");
  ensure(&cache)?;
  for source in urls {
    let (url, size) = thumbnail(&image(source)?, &cache).unwrap_or_default();
    println!("{}", json!({"source":source,"url":url,"size":size}));
  }
  let marker = cache.join(".pruned");
  if marker
    .metadata()
    .and_then(|m| m.modified())
    .ok()
    .and_then(|t| t.elapsed().ok())
    .is_some_and(|d| d.as_secs() < DAY)
  {
    return Ok(());
  }
  fs::File::create(marker)?;
  let mut images: Vec<_> = fs::read_dir(cache)?
    .flatten()
    .map(|e| e.path())
    .filter(|p| p.extension().is_some_and(|x| x == "jpg"))
    .collect();
  images.sort_by_cached_key(|p| std::cmp::Reverse(p.metadata().and_then(|m| m.modified()).ok()));
  for old in images.into_iter().skip(2000) {
    let _ = fs::remove_file(&old);
    let _ = fs::remove_file(old.with_extension("json"));
  }
  Ok(())
}
