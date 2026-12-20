use super::{load, object, schema, validate};
use serde_json::{json, Value};
use std::{
  fs,
  io::{self, Read, Write},
  path::PathBuf,
};

pub(crate) fn local_file(url: &str) -> io::Result<PathBuf> {
  let raw = url
    .strip_prefix("file:")
    .ok_or_else(|| io::Error::other("Choose a local file."))?;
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
  schema()["fields"]
    .as_array()
    .unwrap()
    .iter()
    .find(|f| f["key"] == key && f.get("resetValue").is_some())
    .and_then(|_| key.split_once('.'))
    .ok_or_else(|| io::Error::other("Unsupported profile preference."))
}
pub fn run(action: &str, url: &str, keys: &str) -> io::Result<()> {
  let path = local_file(url)?;
  if !path
    .extension()
    .is_some_and(|ext| ext.eq_ignore_ascii_case("json"))
  {
    return Err(io::Error::other("Choose a local JSON file."));
  }
  let mut data = load()?;
  match action {
    "preview" => {
      if !path.is_file() {
        return Err(io::Error::other("Choose a settings profile."));
      }
      let mut bytes = Vec::new();
      fs::File::open(path)?.take(65537).read_to_end(&mut bytes)?;
      if bytes.len() > 65536 {
        return Err(io::Error::other(
          "Choose a settings profile smaller than 64 KiB.",
        ));
      }
      let profile: Value = serde_json::from_slice(&bytes)?;
      let values = object(&profile["values"])?;
      if profile["format"] != "dotfiles-settings-v1" || values.is_empty() {
        return Err(io::Error::other("Unsupported settings profile."));
      }
      for (key, value) in values {
        let (section, name) = field(key)?;
        data[section][name] = value.clone();
      }
      validate(&data)?;
      println!("{}", profile["values"]);
    }
    "export" => {
      let keys: Vec<String> = serde_json::from_str(keys)?;
      if keys.is_empty() {
        return Err(io::Error::other("Choose supported preferences."));
      }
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
      temp.persist_noclobber(path).map_err(|e| e.error)?;
    }
    _ => return Err(io::Error::other("Unknown profile action.")),
  }
  Ok(())
}
