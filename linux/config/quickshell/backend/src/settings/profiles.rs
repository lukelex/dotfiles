use super::{load, object, schema, validate};
use serde_json::{json, Value};
use std::{
  fs,
  io::{self, Read, Write},
  os::unix::fs::OpenOptionsExt,
  path::PathBuf,
};

pub fn local_file(url: &str) -> io::Result<PathBuf> {
  let raw = url
    .strip_prefix("file:")
    .ok_or_else(|| io::Error::other("Choose a local file."))?;
  if raw.starts_with("//") && !raw.starts_with("///") && !raw.starts_with("//localhost/") {
    return Err(io::Error::other("Choose a local file."));
  }
  let path = raw
    .strip_prefix("//localhost/")
    .map(|s| format!("/{s}"))
    .unwrap_or_else(|| raw.strip_prefix("//").unwrap_or(raw).to_owned());
  let mut decoded = Vec::new();
  let mut it = path.split(['?', '#']).next().unwrap().bytes();
  let hex = |c: u8| (c as char).to_digit(16).map(|n| n as u8);
  while let Some(b) = it.next() {
    if b == b'%' {
      let pair = it
        .next()
        .and_then(hex)
        .zip(it.next().and_then(hex))
        .ok_or_else(|| io::Error::other("Invalid file URL."))?;
      decoded.push(pair.0 * 16 + pair.1);
    } else {
      decoded.push(b);
    }
  }
  let path = PathBuf::from(String::from_utf8(decoded).map_err(io::Error::other)?);
  if !path.is_absolute() {
    return Err(io::Error::other("Choose a local file."));
  }
  Ok(path)
}
fn field(key: &str) -> io::Result<(&str, &str)> {
  schema()
    .fields
    .iter()
    .find(|f| f.key == key && f.resettable)
    .and_then(|_| key.split_once('.'))
    .ok_or_else(|| io::Error::other("Unsupported profile preference."))
}
pub fn run(action: &str, url: &str, keys: &str) -> io::Result<String> {
  let path = local_file(url)?;
  if !path
    .extension()
    .is_some_and(|ext| ext.eq_ignore_ascii_case("json"))
  {
    return Err(io::Error::other("Choose a local JSON file."));
  }
  match action {
    "preview" => {
      // Check the opened descriptor so a FIFO swap cannot stall the settings queue.
      let file = fs::File::options()
        .read(true)
        .custom_flags(libc::O_NONBLOCK | libc::O_NOCTTY)
        .open(path)?;
      let meta = file.metadata()?;
      let too_large = || io::Error::other("Choose a settings profile smaller than 64 KiB.");
      if !meta.is_file() || meta.len() > 65536 {
        return Err(too_large());
      }
      let mut bytes = Vec::new();
      file.take(65537).read_to_end(&mut bytes)?;
      if bytes.len() > 65536 {
        return Err(too_large());
      }
      let profile: Value = serde_json::from_slice(&bytes)?;
      let values = object(&profile["values"])?;
      if profile["format"] != "dotfiles-settings-v1" || values.is_empty() {
        return Err(io::Error::other("Unsupported settings profile."));
      }
      let mut data = load()?;
      for (key, value) in values {
        let (section, name) = field(key)?;
        data[section][name] = value.clone();
      }
      validate(&data)?;
      return Ok(profile["values"].to_string());
    }
    "export" => {
      let keys: Vec<String> = serde_json::from_str(keys)?;
      if keys.is_empty() {
        return Err(io::Error::other("Choose supported preferences."));
      }
      let data = load()?;
      let mut values = json!({});
      for key in keys {
        let (section, name) = field(&key)?;
        values[&key] = data[section][name].clone();
      }
      let mut temp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
      writeln!(
        temp,
        "{}",
        serde_json::to_string_pretty(&json!({"format":"dotfiles-settings-v1","values":values}))?
      )?;
      temp.as_file().sync_all()?;
      temp.persist_noclobber(path).map_err(|e| {
        if e.error.kind() == io::ErrorKind::AlreadyExists {
          io::Error::other("That name is already in use. Choose a new profile name.")
        } else {
          e.error
        }
      })?;
    }
    _ => return Err(io::Error::other("Unknown profile action.")),
  }
  Ok(String::new())
}
