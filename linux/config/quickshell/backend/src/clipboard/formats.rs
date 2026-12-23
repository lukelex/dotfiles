use super::{Result, IMAGES, TEXT, URI};
use percent_encoding::{percent_decode_str, utf8_percent_encode, NON_ALPHANUMERIC};
use serde_json::{json, Value};
use std::{
  collections::BTreeSet,
  path::{Path, PathBuf},
};

pub fn files(data: &[u8]) -> Result<Vec<PathBuf>> {
  let lines = std::str::from_utf8(data)?
    .lines()
    .filter(|s| !s.is_empty() && !s.starts_with('#'));
  let mut paths = Vec::new();
  for (i, line) in lines.enumerate() {
    if i == 0 && matches!(line, "cut" | "copy") {
      continue;
    }
    let (scheme, rest) = line.split_once(':').ok_or("missing scheme")?;
    if !scheme.eq_ignore_ascii_case("file") || rest.contains(['?', '#', '\r', '\0']) {
      return Err("invalid URI".into());
    }
    let raw = if let Some(host) = rest.strip_prefix("//") {
      host
        .strip_prefix("localhost/")
        .or_else(|| host.strip_prefix('/'))
        .ok_or("remote file")?
    } else {
      rest.strip_prefix('/').ok_or("relative file")?
    };
    let decoded = percent_decode_str(raw).decode_utf8()?;
    if decoded.contains('\0') {
      return Err("invalid path".into());
    }
    let path: PathBuf = Path::new("/").join(&*decoded).components().collect();
    paths.push(path);
  }
  if paths.is_empty() {
    return Err("empty list".into());
  }
  Ok(paths)
}

pub fn uri(path: &Path) -> String {
  const ESCAPE: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
    .remove(b'/')
    .remove(b'-')
    .remove(b'.')
    .remove(b'_')
    .remove(b'~');
  format!(
    "file://{}",
    utf8_percent_encode(&path.to_string_lossy(), ESCAPE)
  )
}

pub fn uris(paths: &[PathBuf]) -> Vec<u8> {
  let mut data = String::new();
  for path in paths {
    data.push_str(&uri(path));
    data.push_str("\r\n");
  }
  data.into_bytes()
}

fn shorten(s: &str, limit: usize) -> String {
  s.chars().take(limit).collect()
}

pub fn describe(mime: &str, data: &mut Vec<u8>) -> Result<Value> {
  if mime == URI {
    let paths = files(data)?;
    *data = uris(&paths);
    let types: BTreeSet<_> = paths
      .iter()
      .map(|p| mime_guess::from_path(p).first_raw().unwrap_or("File"))
      .collect();
    let mut name = paths[0]
      .file_name()
      .and_then(|s| s.to_str())
      .unwrap_or("/")
      .to_owned();
    let label = if paths.len() > 1 {
      name.push_str(&format!(" + {} more", paths.len() - 1));
      format!("{} files", paths.len())
    } else {
      types.first().unwrap().to_string()
    };
    let symbol = match label.split('/').next() {
      Some("image") => "gallery-horizontal-end",
      Some("audio") => "headphones",
      Some("video") => "clapperboard",
      _ => "box",
    };
    let mut detail = format!("{label} ·");
    for path in &paths {
      detail.push(' ');
      detail.push_str(&path.to_string_lossy());
      if detail.len() >= 4096 {
        break;
      }
    }
    let terms = types.into_iter().collect::<Vec<_>>().join(" ");
    return Ok(
      json!({"name":name,"detail":shorten(&detail,1024),"kind":"file","symbol":symbol,"terms":shorten(&terms,512)}),
    );
  }
  if IMAGES.contains(&mime) {
    return Ok(
      json!({"name":format!("{} image",mime[6..].to_uppercase()),"kind":"image",
      "detail":format!("{} KiB",(data.len()/1024).max(1)),"terms":mime}),
    );
  }
  if mime != TEXT || data.contains(&0) {
    return Err("invalid text".into());
  }
  let sample = shorten(std::str::from_utf8(data)?, 2048);
  let name = sample.split_whitespace().collect::<Vec<_>>().join(" ");
  Ok(
    json!({"name":if name.is_empty() {"Whitespace".into()} else {shorten(&name,512)},
    "detail":"Text","kind":"text","symbol":"copy","terms":TEXT}),
  )
}
