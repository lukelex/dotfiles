use rusqlite::{Connection, OpenFlags};
use serde_json::{json, Value};
use std::{
  collections::BTreeSet,
  env,
  ffi::{c_char, c_void, CStr},
  fs,
  path::{Path, PathBuf},
  ptr,
  time::Duration,
};

type Node = *mut c_void;
#[link(name = "plist-2.0")]
extern "C" {
  fn plist_from_memory(
    data: *const c_char,
    len: u32,
    root: *mut Node,
    format: *mut libc::c_int,
  ) -> libc::c_int;
  fn plist_dict_get_item(root: Node, key: *const c_char) -> Node;
  fn plist_get_string_ptr(node: Node, len: *mut u64) -> *const c_char;
  fn plist_free(root: Node);
}

struct Plist(Node);
impl Drop for Plist {
  fn drop(&mut self) {
    unsafe { plist_free(self.0) }
  }
}
impl Plist {
  fn parse(bytes: &[u8]) -> Option<Self> {
    let mut root = ptr::null_mut();
    // libplist owns the decoded XML or binary tree; children borrow the root.
    unsafe {
      plist_from_memory(
        bytes.as_ptr().cast(),
        bytes.len().try_into().ok()?,
        &mut root,
        ptr::null_mut(),
      );
    }
    (!root.is_null()).then(|| Self(root))
  }
  fn get(&self, key: &CStr) -> Option<&str> {
    let child = unsafe { plist_dict_get_item(self.0, key.as_ptr()) };
    if child.is_null() {
      return None;
    }
    let mut len = 0;
    let value = unsafe { plist_get_string_ptr(child, &mut len) };
    if value.is_null() {
      return None;
    }
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(value.cast(), len as usize) }).ok()
  }
}

fn root() -> PathBuf {
  let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
  let expand = |path: PathBuf| match path.strip_prefix("~") {
    Ok(rel) => home.join(rel),
    Err(_) => path,
  };
  let xdg = |key: &str, fallback: &str| {
    env::var_os(key)
      .filter(|s| !s.is_empty())
      .map(PathBuf::from)
      .map(expand)
      .unwrap_or_else(|| home.join(fallback))
  };
  let config = xdg("XDG_CONFIG_HOME", ".config").join("Zeal/Zeal.conf");
  let mut docsets = false;
  let mut root = xdg("XDG_DATA_HOME", ".local/share").join("Zeal/Zeal/docsets");
  for line in fs::read_to_string(config)
    .unwrap_or_default()
    .lines()
    .map(str::trim)
  {
    if line.starts_with('[') {
      docsets = line == "[docsets]";
    }
    if docsets {
      if let Some((key, path)) = line.split_once(['=', ':']) {
        if key.trim().eq_ignore_ascii_case("path") {
          root = expand(path.trim().trim_matches('"').into());
        }
      }
    }
  }
  root
}

fn keys(bundle: &Path) -> Option<BTreeSet<String>> {
  let info = Plist::parse(&fs::read(bundle.join("Contents/Info.plist")).ok()?)?;
  let mut keys = BTreeSet::new();
  let mut add = |key: &str| {
    if key.starts_with(|c: char| c.is_ascii_alphabetic())
      && key.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
    {
      keys.insert(key.to_ascii_lowercase());
    }
  };
  for field in [
    c"DocSetPlatformFamily",
    c"DashDocSetPluginKeyword",
    c"DashDocSetKeyword",
  ] {
    if let Some(key) = info.get(field) {
      add(key);
    }
  }
  if let Some(family) = info
    .get(c"DashDocSetFamily")
    .filter(|s| !s.contains("dashtoc"))
  {
    add(family);
  }
  let meta = bundle.join("meta.json");
  if meta.exists() {
    let meta: Value = serde_json::from_slice(&fs::read(meta).ok()?).ok()?;
    if let Some(extra) = meta["extra"]["keywords"].as_array() {
      for key in extra.iter().filter_map(Value::as_str) {
        add(key);
      }
    }
  }
  Some(keys)
}

fn docsets() -> impl Iterator<Item = (PathBuf, BTreeSet<String>)> {
  fs::read_dir(root())
    .into_iter()
    .flatten()
    .flatten()
    .filter_map(|entry| {
      let bundle = entry.path();
      let index = bundle.join("Contents/Resources/docSet.dsidx");
      if bundle.extension()? != "docset" || !index.is_file() {
        return None;
      }
      Some((index, keys(&bundle)?))
    })
}

pub fn keywords() -> Value {
  json!(docsets()
    .flat_map(|(_, keys)| keys)
    .collect::<BTreeSet<_>>())
}

fn rank(name: &str, query: &str, parts: &[&str]) -> Option<(bool, usize, usize, usize)> {
  let symbol = name.to_lowercase();
  let len = name.chars().count();
  if symbol.starts_with(query) {
    return Some((false, 0, 0, len));
  }
  let chars: Vec<_> = symbol.chars().collect();
  let mut cursor: usize = 0;
  let mut penalty = 0;
  for (index, part) in parts.iter().enumerate() {
    if index + 1 == parts.len() {
      let member: Vec<_> = format!(".{part}").chars().collect();
      let start = cursor.saturating_sub(1);
      if let Some(pos) = chars[start..]
        .windows(member.len())
        .rposition(|w| w == member)
      {
        cursor = start + pos + 1;
      }
    }
    for (i, c) in part.chars().enumerate() {
      let pos = cursor + chars[cursor..].iter().position(|&ch| ch == c)?;
      if pos > 0 && !".:#_ ".contains(chars[pos - 1]) {
        if i == 0 {
          penalty += 5;
        } else if pos != cursor {
          penalty += 2;
        }
      }
      cursor = pos + 1;
    }
  }
  Some((
    true,
    penalty + usize::from(cursor < chars.len()),
    cursor,
    len,
  ))
}

pub fn suggest(keyword: &str, text: &str) -> Value {
  let query = text.trim().to_lowercase();
  if query.is_empty() || query.chars().count() > 128 {
    return json!([]);
  }
  let mut parts: Vec<_> = query
    .split(|c: char| c.is_whitespace() || ".#:".contains(c))
    .filter(|s| !s.is_empty())
    .collect();
  if parts.is_empty() {
    parts.push(&query);
  }
  let mut pattern = String::from("%");
  for c in parts.iter().flat_map(|p| p.chars()) {
    if "\\%_".contains(c) {
      pattern.push('\\');
    }
    pattern.push(c);
    pattern.push('%');
  }
  let mut best = BTreeSet::new();
  for (index, keys) in docsets() {
    if !keys.contains(keyword) {
      continue;
    }
    let Ok(db) = Connection::open_with_flags(index, OpenFlags::SQLITE_OPEN_READ_ONLY) else {
      continue;
    };
    if db.busy_timeout(Duration::from_millis(100)).is_err() {
      continue;
    }
    let Ok(mut stmt) = db.prepare(r"SELECT name FROM searchIndex WHERE name LIKE ? ESCAPE '\'")
    else {
      continue;
    };
    let Ok(rows) = stmt.query_map([&pattern], |row| row.get::<_, String>(0)) else {
      continue;
    };
    for name in rows.flatten() {
      if let Some(score) = rank(&name, &query, &parts) {
        best.insert((score, name));
        if best.len() > 12 {
          best.pop_last();
        }
      }
    }
  }
  json!(best.into_iter().map(|(_, name)| name).collect::<Vec<_>>())
}

#[test]
fn keywords_and_member_boundaries() {
  let dir = tempfile::tempdir().unwrap();
  fs::create_dir(dir.path().join("Contents")).unwrap();
  fs::write(dir.path().join("Contents/Info.plist"),b"<plist version=\"1.0\"><dict><key>DocSetPlatformFamily</key><string>Ruby</string></dict></plist>").unwrap();
  fs::write(
    dir.path().join("meta.json"),
    r#"{"extra":{"keywords":["rb","not valid"]}}"#,
  )
  .unwrap();
  assert_eq!(
    keys(dir.path()).unwrap(),
    BTreeSet::from(["rb".into(), "ruby".into()])
  );
  assert!(
    rank("Array.map", "arr mp", &["arr", "mp"]) < rank("Array.empty?", "arr mp", &["arr", "mp"])
  );
}
