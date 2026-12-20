use crate::{server::Output, settings::home};
use indexmap::IndexMap;
use serde::Deserialize;
use std::{
  fs,
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
  path::{Path, PathBuf},
  time::{Duration, Instant},
};

fn children(dir: &Path) -> Vec<PathBuf> {
  let mut paths = fs::read_dir(dir)
    .into_iter()
    .flatten()
    .flatten()
    .map(|e| e.path())
    .collect::<Vec<_>>();
  paths.sort_unstable();
  paths
}

fn valid(name: &str) -> bool {
  !name.is_empty()
    && name.len() <= 251
    && !name.contains('/')
    && !name.chars().any(char::is_control)
}

fn search(name: &str, roots: &[PathBuf], pixmaps: &Path) -> Option<PathBuf> {
  let files = ["png", "svg", "xpm"].map(|ext| format!("{name}.{ext}"));
  let find = |dir: &Path| {
    files
      .iter()
      .map(|file| dir.join(file))
      .find(|p| p.is_file())
  };
  for root in roots {
    let hicolor = root.join("hicolor");
    for theme in
      std::iter::once(hicolor.clone()).chain(children(root).into_iter().filter(|p| *p != hicolor))
    {
      for size in children(&theme) {
        if let Some(path) = find(&size.join("apps")) {
          return Some(path);
        }
      }
    }
  }
  find(pixmaps)
}

pub fn lookup(name: &str) -> io::Result<Option<PathBuf>> {
  if !valid(name) {
    return Ok(None);
  }
  Ok(search(
    name,
    &[
      home()?.join(".local/share/icons"),
      "/usr/share/icons".into(),
    ],
    Path::new("/usr/share/pixmaps"),
  ))
}

const LIMIT: usize = 512;
const TTL: Duration = Duration::from_secs(60);

#[derive(Default)]
struct Cache(IndexMap<String, (Instant, Option<PathBuf>)>);

impl Cache {
  fn resolve(
    &mut self,
    name: &str,
    now: Instant,
    find: impl FnOnce(&str) -> io::Result<Option<PathBuf>>,
  ) -> io::Result<Option<PathBuf>> {
    if !valid(name) {
      return Ok(None);
    }
    if let Some((when, path)) = self.0.get(name) {
      if now.duration_since(*when) < TTL {
        return Ok(path.clone());
      }
    }
    let path = find(name)?;
    self.0.shift_remove(name);
    if self.0.len() >= LIMIT {
      self.0.shift_remove_index(0);
    }
    self.0.insert(name.into(), (now, path.clone()));
    Ok(path)
  }
}

#[derive(Deserialize)]
struct Request {
  id: u64,
  name: String,
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  let mut cache = Cache::default();
  for line in BufReader::new(input).lines() {
    let Ok(Request { id, name }) = serde_json::from_str(&line?) else {
      continue;
    };
    let path = cache.resolve(&name, Instant::now(), lookup)?;
    out.data(
      serde_json::json!({ "id": id, "name": name, "path": path.as_deref().and_then(Path::to_str) }),
    )?;
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn bounds_hits_and_misses_and_retries_after_expiry() {
    let mut cache = Cache::default();
    let now = Instant::now();
    for i in 0..=LIMIT {
      cache.resolve(&i.to_string(), now, |_| Ok(None)).unwrap();
    }
    assert_eq!(cache.0.len(), LIMIT);
    assert!(!cache.0.contains_key("0"));
    assert_eq!(cache.resolve("1", now, |_| panic!()).unwrap(), None);
    let path = Some(PathBuf::from("/installed.png"));
    cache.resolve("1", now + TTL, |_| Ok(path.clone())).unwrap();
    assert_eq!(cache.resolve("1", now + TTL, |_| panic!()).unwrap(), path);
    assert_eq!(cache.0.len(), LIMIT);
  }

  #[test]
  fn lookup_order() {
    let temp = tempfile::tempdir().unwrap();
    let roots = [temp.path().join("user"), temp.path().join("system")];
    let paths = [
      roots[0].join("hicolor/16/apps/test.png"),
      roots[0].join("hicolor/16/apps/test.svg"),
      roots[0].join("aaa/16/apps/test.xpm"),
      roots[1].join("hicolor/16/apps/test.png"),
      temp.path().join("test.png"),
    ];
    for path in &paths {
      fs::create_dir_all(path.parent().unwrap()).unwrap();
      fs::write(path, []).unwrap();
    }
    for path in paths {
      assert_eq!(search("test", &roots, temp.path()).as_ref(), Some(&path));
      fs::remove_file(path).unwrap();
    }
    assert_eq!(search("test", &roots, temp.path()), None);
  }

  #[test]
  fn rejects_invalid_names() {
    for name in ["", "../test", "a\nb", "a\0", &"x".repeat(252)] {
      assert!(!valid(name));
    }
    assert!(valid("org.example.App-symbolic"));
  }
}
