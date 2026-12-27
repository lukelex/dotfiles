//! One-shot application picker queries. Keep GTK initialization in the emoji caller.
mod providers;
mod time;
mod unicode;
mod zeal;

use crate::clipboard::uri;
use gio::glib;
use serde_json::{json, Value};
use std::{env, io, path::Path, process::Command};

pub fn lookup(mode: &str, input: &str) -> io::Result<Value> {
  if mode == "fx" {
    return Ok(providers::rates());
  }
  if mode == "keywords" {
    return Ok(zeal::keywords());
  }
  if mode == "zeal" {
    let (key, query): (String, String) = serde_json::from_str(input)?;
    return Ok(zeal::suggest(&key, &query));
  }
  let text: String = serde_json::from_str(input)?;
  Ok(match mode {
    "define" | "tr" => providers::words(mode, &text),
    "tz" | "base64" | "unicode" => local(mode, &text)?,
    "file" => files(&text).unwrap_or_else(|_| json!({"error":"Lookup unavailable. Try again."})),
    _ => return Err(io::Error::other("Unknown picker mode")),
  })
}

/// Bounded local operations safe to run in the existing action worker.
pub fn local(mode: &str, text: &str) -> io::Result<Value> {
  match mode {
    "tz" => Ok(time::zones(text, glib::real_time() / 1_000_000)),
    "base64" => Ok(convert(text)),
    "unicode" => Ok(unicode::search(text)),
    _ => Err(io::Error::other("Unsupported local lookup")),
  }
}

pub fn emoji() -> io::Result<Vec<[String; 3]>> {
  type Entry = (Vec<u32>, String, String, Vec<String>, Vec<String>, u32);
  let bytes = gio::resources_lookup_data(
    "/org/gtk/libgtk/emoji/en.data",
    gio::ResourceLookupFlags::NONE,
  )
  .map_err(io::Error::other)?;
  let catalog = glib::Variant::from_bytes::<Vec<Entry>>(&bytes);
  if !catalog.is_normal_form() {
    return Err(io::Error::other("Unsupported GTK emoji catalog"));
  }
  let mut rows = Vec::new();
  for entry in catalog.iter() {
    let (codes, name, _, terms, _, _) = entry
      .get::<Entry>()
      .ok_or_else(|| io::Error::other("Invalid emoji"))?;
    let glyph: String = codes
      .into_iter()
      .filter(|c| !matches!(c, 0 | 0x1f3fb..=0x1f3ff))
      .filter_map(char::from_u32)
      .collect();
    if !glyph.is_empty() {
      rows.push([glyph, name, terms.join(" ")]);
    }
  }
  Ok(rows)
}

fn decode(value: &str) -> Option<String> {
  let mut raw = value
    .split_whitespace()
    .collect::<String>()
    .replace('-', "+")
    .replace('_', "/");
  let data = raw.trim_end_matches('=');
  // GLib skips invalid bytes; validate the alphabet and padding before decoding.
  if data.is_empty()
    || !data
      .bytes()
      .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/'))
    || data.len() % 4 == 1
    || raw.len() > data.len().next_multiple_of(4)
  {
    return None;
  }
  while raw.len() % 4 != 0 {
    raw.push('=');
  }
  String::from_utf8(glib::base64_decode(&raw))
    .ok()
    .filter(|s| !s.is_empty() && !s.contains('\0'))
}

fn convert(text: &str) -> Value {
  let value = text
    .strip_prefix("decode ")
    .or_else(|| text.strip_prefix("encode "))
    .unwrap_or(text);
  if value.is_empty() {
    return json!({"error":"Enter text to encode or decode"});
  }
  let mut rows = Vec::new();
  if !text.starts_with("encode ") {
    if let Some(decoded) = decode(value) {
      rows.push(json!({"name":decoded,"detail":"Decode UTF-8 · Enter to copy","symbol":"copy"}));
    }
  }
  if !text.starts_with("decode ") {
    rows.push(json!({"name":glib::base64_encode(value.as_bytes()).as_str(),"detail":"Encode UTF-8 · Enter to copy","symbol":"copy"}));
  }
  if rows.is_empty() {
    json!({"error":"Expected Base64 containing UTF-8 text"})
  } else {
    json!({"rows":rows})
  }
}

fn mime<'a>(name: &str, system: &std::collections::HashMap<&str, &'a str>) -> &'a str {
  let ext = name.rsplit_once('.').map(|(_, ext)| ext);
  match ext {
    Some("gz" | "tgz") => "application/gzip",
    Some("xz" | "txz") => "application/xz",
    Some("bz2" | "tbz2") => "application/bzip2",
    Some("Z") => "application/compress",
    Some("svgz") => "application/gzip",
    _ => {
      let suffix = ext.unwrap_or("").to_ascii_lowercase();
      if let Some(mime) = system.get(suffix.as_str()) {
        return mime;
      }
      match suffix.as_str() {
        "py" => "text/x-python",
        "yaml" | "yml" => "application/yaml",
        "cpp" | "hpp" | "toml" => "application/octet-stream",
        _ => mime_guess::from_path(name)
          .first_raw()
          .unwrap_or("application/octet-stream"),
      }
    }
  }
}

fn files(text: &str) -> io::Result<Value> {
  let home = env::var_os("HOME").ok_or_else(|| io::Error::other("Missing HOME"))?;
  let home = Path::new(&home);
  let mut fd = Command::new("fd");
  // query::run creates a process group. Stop the scan even if the picker
  // cancels this one-shot parent before its three-second deadline.
  use std::os::unix::process::CommandExt;
  let parent = std::process::id();
  unsafe {
    fd.pre_exec(move || {
      if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL) != 0 {
        return Err(io::Error::last_os_error());
      }
      if libc::getppid() as u32 != parent {
        return Err(io::Error::from_raw_os_error(libc::EINTR));
      }
      Ok(())
    });
  }
  fd.current_dir(home).args([
    "--color=never",
    "-0",
    "-i",
    "-F",
    "-t",
    "f",
    "-t",
    "d",
    "--threads",
    "2",
    "--max-results",
    "100",
    "--exclude",
    "node_modules",
  ]);
  if text.contains('/') {
    fd.arg("--full-path");
  }
  fd.args(["--", text.strip_prefix("~/").unwrap_or(text), "."]);
  let result = crate::query::run(&mut fd, 3, None)?;
  if !result.status.success() {
    return Err(io::Error::other("File search failed"));
  }
  let Ok(paths) = std::str::from_utf8(&result.stdout) else {
    return Ok(json!({"error":"Invalid response"}));
  };
  let query = glib::casefold(text);
  let mut paths: Vec<_> = paths
    .split('\0')
    .map(|p| p.trim_start_matches("./").trim_end_matches('/'))
    .filter(|p| !p.is_empty())
    .collect();
  paths.sort_by_cached_key(|p| {
    let name = glib::casefold(p.rsplit('/').next().unwrap());
    (
      name != query,
      !name.starts_with(query.as_str()),
      p.matches('/').count(),
      glib::casefold(p),
    )
  });
  // Python mimetypes applies the system table on top of its built-in types.
  let table = std::fs::read_to_string("/etc/mime.types").unwrap_or_default();
  let mut system = std::collections::HashMap::new();
  for line in table.lines() {
    let mut fields = line.split('#').next().unwrap().split_whitespace();
    if let Some(kind) = fields.next() {
      for ext in fields {
        system.insert(ext, kind);
      }
    }
  }
  let rows: Vec<_> = paths
    .into_iter()
    .map(|p| {
      let path = home.join(p);
      let directory = path.is_dir();
      let name = p.rsplit('/').next().unwrap();
      let mime = mime(name, &system);
      json!({"name":name,"detail":format!("~/{p}"),"url":uri(&path),"directory":directory,
      "parentUrl":uri(path.parent().unwrap_or(home)),
      "icon":if directory {"folder".to_string()} else {mime.replace('/',"-")},
      "fallbackIcon":format!("{}-x-generic",mime.split('/').next().unwrap())})
    })
    .collect();
  Ok(json!({"rows":rows}))
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn utf8_and_invalid_base64() {
    let encoded = convert("encode 你好\nhello!");
    assert_eq!(
      convert(encoded["rows"][0]["name"].as_str().unwrap())["rows"][0]["name"],
      "你好\nhello!"
    );
    for bad in ["!!!", "/w==", "AA", "a", "YQ==="] {
      assert!(convert(&format!("decode {bad}"))["error"].is_string());
    }
    assert_eq!(decode("Y Q").unwrap(), "a");
  }
}
