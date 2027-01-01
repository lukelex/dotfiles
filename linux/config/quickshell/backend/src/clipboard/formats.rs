use super::Result;
use percent_encoding::{percent_decode_str, utf8_percent_encode, NON_ALPHANUMERIC};
use std::path::{Path, PathBuf};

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
