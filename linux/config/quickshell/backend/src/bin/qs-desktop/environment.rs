use super::{config, text, Result};
use qs_backend::atomic;
use serde_json::{json, Value};
use std::{collections::BTreeMap, fs};

const HEADER: &str = "# Desktop and interactive shells";
fn validate(name: &str, value: &str) -> Result<()> {
  if name.is_empty()
    || !name
      .bytes()
      .enumerate()
      .all(|(i, c)| c == b'_' || c.is_ascii_alphabetic() || i > 0 && c.is_ascii_digit())
  {
    return Err("Use a variable name starting with a letter or underscore.".into());
  }
  let upper = name.to_ascii_uppercase();
  if ["PASSWORD", "SECRET", "TOKEN", "PRIVATE_KEY", "API_KEY"]
    .iter()
    .any(|key| upper.contains(key))
  {
    return Err("Use 1Password for credentials.".into());
  }
  if value.chars().any(|c| {
    c.is_control()
      || c != ' ' && c.is_whitespace()
      || matches!(c,'"'|'\\'|'$'|'\u{200b}'..='\u{200f}'|'\u{202a}'..='\u{202e}'|'\u{feff}')
  }) {
    return Err("Enter a literal value without double quotes, backslashes or dollar signs.".into());
  }
  Ok(())
}
fn shareable(name: &str) -> bool {
  name.starts_with(|c: char| c.is_ascii_uppercase())
    && !name.bytes().any(|c| c.is_ascii_lowercase())
    && !matches!(
      name,
      "HOME"
        | "SHELL"
        | "IFS"
        | "PWD"
        | "UID"
        | "EUID"
        | "ZDOTDIR"
        | "XDG_CONFIG_HOME"
        | "DISPLAY"
        | "WAYLAND_DISPLAY"
        | "XDG_RUNTIME_DIR"
        | "XDG_SESSION_TYPE"
        | "XDG_CURRENT_DESKTOP"
    )
}
pub fn handle(action: &str, args: &Value) -> Result<Value> {
  let path = config()?.join("environment.d/90-quickshell.conf");
  if path.is_symlink() {
    return Err("Cannot manage a linked drop-in.".into());
  }
  let contents = if path.try_exists()? {
    fs::read_to_string(&path)?
  } else {
    String::new()
  };
  let mut values = BTreeMap::new();
  let mut shared = false;
  for line in contents.lines() {
    if line == HEADER && !shared {
      shared = true;
      continue;
    }
    let (name, value) = line
      .strip_suffix('"')
      .and_then(|s| s.split_once("=\""))
      .ok_or("Unexpected drop-in format.")?;
    validate(name, value)?;
    if values.insert(name, (value, shared)).is_some() {
      return Err("Unexpected drop-in format.".into());
    }
  }
  if matches!(action, "save" | "remove") {
    let name = text(args, "name")?;
    let current = values.get(name);
    if args.get("previous") != Some(&json!(current.map(|v| v.0)))
      || current.is_some_and(|v| v.1) != (args["wasShared"] == true)
    {
      return Err("Variable changed. Refresh before editing.".into());
    }
    if action == "remove" {
      values.remove(name).ok_or("Variable no longer available.")?;
    } else {
      let value = text(args, "value")?;
      validate(name, value)?;
      let shared = args["shared"] == true;
      if shared && !shareable(name) {
        return Err("Use an uppercase, non-session variable for desktop apps.".into());
      }
      values.insert(name, (value, shared));
    }
    let mut output = String::new();
    for group in [false, true] {
      if group && values.values().any(|v| v.1) {
        output.push_str(HEADER);
        output.push('\n');
      }
      for (key, (value, shared)) in &values {
        if *shared == group {
          output.push_str(&format!("{key}=\"{value}\"\n"));
        }
      }
    }
    atomic(&path, &output)?;
  }
  let variables = values
    .into_iter()
    .map(|(name, (value, shared))| json!({"name":name,"value":value,"shared":shared}))
    .collect::<Vec<_>>();
  Ok(
    json!({"variables":variables,"notice":if action=="read"{""}else{"Saved. Start a new session to pick up changes."}}),
  )
}
