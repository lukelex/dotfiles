use super::{command, config, home, text, Result};
use crate::atomic;
use gio::{
  glib, prelude::*, AppInfo, DesktopAppInfo, Settings, SettingsSchema, SettingsSchemaSource,
};
use serde_json::{json, Value};
use std::{
  collections::BTreeSet,
  env, fs,
  path::{Path, PathBuf},
};

pub fn settings(id: &str) -> Option<(SettingsSchema, Settings)> {
  let schema = SettingsSchemaSource::default()?.lookup(id, true)?;
  let settings = Settings::new_full(&schema, None::<&gio::SettingsBackend>, None);
  Some((schema, settings))
}
fn target(path: &Path) -> Result<PathBuf> {
  if path.exists() {
    return Ok(path.canonicalize()?);
  }
  if path.is_symlink() {
    return Err("Cannot replace a broken configuration link.".into());
  }
  Ok(path.to_owned())
}
fn contents(path: &Path) -> Result<String> {
  if path.try_exists()? {
    Ok(fs::read_to_string(path)?)
  } else {
    Ok(String::new())
  }
}
fn section(path: &Path, name: &str, fields: &[(&str, String)]) -> Result<()> {
  if fields.is_empty() {
    return Ok(());
  }
  let path = target(path)?;
  let raw = contents(&path)?;
  let mut lines = raw.lines().map(str::to_owned).collect::<Vec<_>>();
  let header = format!("[{name}]");
  let start = lines
    .iter()
    .position(|line| line == &header)
    .unwrap_or_else(|| {
      if name == "Default Applications" {
        lines.push(String::new());
      }
      lines.push(header);
      lines.len() - 1
    })
    + 1;
  let end = lines[start..]
    .iter()
    .position(|line| line.starts_with('['))
    .map_or(lines.len(), |n| start + n);
  let mut entries = fields
    .iter()
    .map(|(k, v)| format!("{k}={v}"))
    .collect::<Vec<_>>();
  for line in &lines[start..end] {
    let key = line.split('=').next().unwrap().trim();
    if !fields.iter().any(|(k, _)| *k == key) {
      entries.push(line.clone());
    }
  }
  lines.splice(start..end, entries);
  atomic(&path, &(lines.join("\n") + "\n"))?;
  Ok(())
}
pub fn defaults(action: &str, args: &Value) -> Result<Value> {
  let dir = config()?;
  let terminal = dir.join("xdg-terminals.list");
  let apps = AppInfo::all()
    .into_iter()
    .filter(|a| a.should_show())
    .filter_map(|app| {
      let id = app.id()?.to_string();
      let categories = app
        .downcast_ref::<DesktopAppInfo>()
        .and_then(|a| a.categories())
        .unwrap_or_default();
      let term = categories.split(';').any(|s| s == "TerminalEmulator");
      Some((
        id,
        app.display_name().to_string(),
        app.supported_types(),
        term,
      ))
    })
    .collect::<Vec<_>>();
  let mut roles = Vec::new();
  let types: &[(&str, &[&str])] = &[
    (
      "Browser",
      &[
        "x-scheme-handler/http",
        "x-scheme-handler/https",
        "text/html",
        "application/xhtml+xml",
      ],
    ),
    ("Text editor", &["text/plain"]),
    ("File manager", &["inode/directory"]),
    ("Email", &["x-scheme-handler/mailto"]),
    ("PDF viewer", &["application/pdf"]),
    (
      "Image viewer",
      &["image/png", "image/jpeg", "image/webp", "image/gif"],
    ),
    ("Terminal", &[]),
  ];
  for &(title, mimes) in types {
    let mut options = Vec::new();
    for (id, name, supported, term) in &apps {
      if if mimes.is_empty() {
        *term
      } else {
        supported.iter().any(|s| mimes.contains(&s.as_str()))
      } {
        options.push(json!({"name":name,"id":id}));
      }
    }
    if action == "set" && args["role"] == title {
      let id = text(args, "app")?;
      if !options.iter().any(|o| o["id"] == id) || id.contains(['\n', '\r', ';']) {
        return Err("Application no longer available.".into());
      }
      if mimes.is_empty() {
        let raw = contents(&terminal)?;
        let mut lines = vec![id];
        lines.extend(raw.lines().filter(|s| *s != id));
        atomic(&target(&terminal)?, &(lines.join("\n") + "\n"))?;
      } else {
        let fields = mimes
          .iter()
          .map(|m| (*m, format!("{id};")))
          .collect::<Vec<_>>();
        section(&dir.join("mimeapps.list"), "Default Applications", &fields)?;
      }
      let mut result = defaults("read", args)?;
      result["notice"] = json!(format!("{title} preference saved."));
      return Ok(result);
    }
    let (current, detail) = if let Some(first) = mimes.first() {
      (
        AppInfo::default_for_type(first, false)
          .and_then(|a| a.id())
          .unwrap_or_default()
          .to_string(),
        mimes.join(", "),
      )
    } else {
      (
        contents(&terminal)?
          .lines()
          .find(|s| s.ends_with(".desktop"))
          .unwrap_or_default()
          .to_owned(),
        "For launchers supporting xdg-terminal-exec.".into(),
      )
    };
    options.sort_by_cached_key(|o| glib::casefold(o["name"].as_str().unwrap()));
    roles.push(json!({"title":title,"options":options,"detail":detail,"current":current}));
  }
  if action == "set" {
    return Err("Unknown application role.".into());
  }
  Ok(json!({"roles":roles}))
}

type Overrides = indexmap::IndexMap<String, String>;
fn overrides() -> Result<Overrides> {
  Ok(
    contents(&config()?.join("system-settings/appearance.conf"))?
      .lines()
      .filter_map(|s| s.split_once('='))
      .map(|(k, v)| (k.to_owned(), v.to_owned()))
      .collect(),
  )
}
fn sync(values: &Overrides, mode: Option<&str>) -> Result<()> {
  let dir = config()?;
  let mut gtk = Vec::new();
  for (key, name) in [
    ("font-name", "gtk-font-name"),
    ("icon-theme", "gtk-icon-theme-name"),
    ("cursor-theme", "gtk-cursor-theme-name"),
    ("cursor-size", "gtk-cursor-theme-size"),
  ] {
    if let Some(v) = values.get(key) {
      gtk.push((name, v.clone()));
    }
  }
  if let Some(theme) = mode {
    let dark = theme == "dark";
    gtk.push((
      "gtk-application-prefer-dark-theme",
      u8::from(dark).to_string(),
    ));
    gtk.push((
      "gtk-theme-name",
      if dark {
        "Colloid-Teal-Dark"
      } else {
        "Colloid-Teal-Light"
      }
      .to_owned(),
    ));
    if !values.contains_key("icon-theme") {
      gtk.push(("gtk-icon-theme-name", "Papirus-Dark".into()));
    }
  }
  for version in [3, 4] {
    section(
      &dir.join(format!("gtk-{version}.0/settings.ini")),
      "Settings",
      &gtk,
    )?;
  }
  for version in [5, 6] {
    let path = dir.join(format!("qt{version}ct/qt{version}ct.conf"));
    if let Some(icon) = values.get("icon-theme") {
      section(&path, "Appearance", &[("icon_theme", icon.clone())])?;
    }
    if let Some(font) = values.get("font-name") {
      let (family, size) = font.rsplit_once(' ').ok_or("Invalid interface font.")?;
      section(
        &path,
        "Fonts",
        &[("general", format!("\"{family},{size},-1,5,50,0,0,0,0,0\""))],
      )?;
    }
  }
  Ok(())
}
pub fn restore(mode: &str) -> Result<()> {
  if !matches!(mode, "dark" | "light") {
    return Err("Unknown theme.".into());
  }
  sync(&overrides()?, Some(mode))
}
fn theme_state() -> Result<(PathBuf, &'static str)> {
  let state = env::var_os("XDG_STATE_HOME")
    .filter(|v| !v.is_empty())
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".local/state"))
    .join("dotfiles/color-scheme");
  let old = if fs::read_to_string(&state).is_ok_and(|s| s.trim() == "light") {
    "light"
  } else {
    "dark"
  };
  Ok((state, old))
}
pub fn theme(action: &str) -> Result<String> {
  let (state, old) = theme_state()?;
  let mode = match action {
    "get" => return Ok(old.into()),
    "init" | "apply" => old,
    "dark" | "light" => action,
    "toggle" => {
      if old == "dark" {
        "light"
      } else {
        "dark"
      }
    }
    _ => return Err("Invalid theme action".into()),
  };
  let changed = !matches!(action, "init" | "apply");
  if changed || (action == "init" && !state.exists()) {
    atomic(&target(&state)?, &format!("{mode}\n"))?;
  }
  let values = overrides()?;
  sync(&values, Some(mode))?;
  let dark = mode == "dark";
  let gtk = if dark {
    "Colloid-Teal-Dark"
  } else {
    "Colloid-Teal-Light"
  };
  atomic(
    &target(&home()?.join(".gtkrc-2.0"))?,
    &format!("gtk-theme-name = \"{gtk}\"\ngtk-icon-theme-name = \"Papirus-Dark\"\n"),
  )?;
  if let Some((schema, store)) = settings("org.gnome.desktop.interface") {
    for (key, value) in [
      ("color-scheme", format!("prefer-{mode}")),
      ("gtk-theme", gtk.into()),
      ("icon-theme", "Papirus-Dark".into()),
    ] {
      if key == "icon-theme" && values.contains_key(key) {
        continue;
      }
      if schema.has_key(key) && store.is_writable(key) {
        let _ = store.set_string(key, &value);
      }
    }
    Settings::sync();
  }
  if super::available("kvantummanager") {
    let _ = command(&[
      "kvantummanager",
      "--set",
      if dark { "KvGnomeDark" } else { "KvGnome" },
    ]);
  }
  if changed {
    let icon = if dark { "moon" } else { "sun" };
    let label = if dark { "Dark" } else { "Light" };
    let title = format!("{label} mode enabled");
    let body = format!("Applications will prefer {mode} colors.");
    let mut notice = crate::notify::Notice::new("System", &title);
    notice.body = &body;
    notice.icon = home()?
      .join(format!("dotfiles/linux/config/lucide/svg/{icon}.svg"))
      .to_string_lossy()
      .into_owned();
    notice.tag("theme");
    notice.hint("urgency", 0u8);
    notice.expiry = 3000;
    let _ = notice.send(10);
  }
  Ok(String::new())
}
fn save(settings: &Settings, key: &str, value: &Value) -> Result<()> {
  let v = value
    .as_str()
    .map(str::to_owned)
    .unwrap_or_else(|| value.to_string());
  if v.contains(['"', '\\']) || v.chars().any(char::is_control) {
    return Err("Unsupported toolkit setting.".into());
  }
  let mut values = overrides()?;
  values.insert(key.into(), v.clone());
  if key == "accent-color" {
    let border = match v.as_str() {
      "blue" => "3584e4",
      "teal" => "2190a4",
      "green" => "3a944a",
      "yellow" => "c88800",
      "orange" => "ed5b00",
      "red" => "e62d42",
      "pink" => "d56199",
      "purple" => "9141ac",
      "slate" => "6f8396",
      _ => return Err("Unsupported accent.".into()),
    };
    values.insert("border".into(), border.into());
  }
  if key.starts_with("cursor-") {
    values
      .entry("cursor-theme".into())
      .or_insert_with(|| settings.string("cursor-theme").to_string());
    values
      .entry("cursor-size".into())
      .or_insert_with(|| settings.int("cursor-size").to_string());
  }
  sync(&values, None)?;
  use std::fmt::Write;
  let mut contents = String::new();
  for (key, value) in &values {
    writeln!(contents, "{key}={value}")?;
  }
  atomic(
    &config()?.join("system-settings/appearance.conf"),
    &contents,
  )?;
  if key == "cursor-size" {
    settings.set_int(key, v.parse()?)?;
  } else {
    settings.set_string(key, &v)?;
  }
  Settings::sync();
  if key.starts_with("cursor-")
    && env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some_and(|v| !v.is_empty())
  {
    crate::hypr::command(
      &format!(
        "setcursor {} {}",
        values["cursor-theme"], values["cursor-size"]
      ),
      10,
    )?;
  }
  Ok(())
}
pub fn appearance(action: &str, args: &Value) -> Result<Value> {
  if action == "mode" {
    let mode = text(args, "mode")?;
    if !matches!(mode, "dark" | "light") {
      return Err("Unknown theme.".into());
    }
    theme(mode)?;
  }
  let (_, mode) = theme_state()?;
  let Some((schema, settings)) = settings("org.gnome.desktop.interface") else {
    return Ok(json!({"mode":mode,"choices":[]}));
  };
  let mut icons = BTreeSet::new();
  let mut cursors = BTreeSet::new();
  let sources = [home()?.join(".icons"), glib::user_data_dir().join("icons")]
    .into_iter()
    .chain(
      glib::system_data_dirs()
        .into_iter()
        .map(|p| p.join("icons")),
    );
  for base in sources {
    for entry in fs::read_dir(base).into_iter().flatten().flatten() {
      let name = entry.file_name().to_string_lossy().into_owned();
      if entry.path().join("index.theme").exists() {
        icons.insert(name.clone());
      }
      if entry.path().join("cursors").is_dir() {
        cursors.insert(name);
      }
    }
  }
  let fonts = command(&["fc-list", ":", "family"])?
    .lines()
    .map(|s| format!("{} 11", s.split(',').next().unwrap()))
    .collect();
  let mut choices = Vec::new();
  for (key, label, mut strings) in [
    ("font-name", "Interface font", fonts),
    ("icon-theme", "Icon theme", icons),
    ("cursor-theme", "Cursor theme", cursors),
    ("cursor-size", "Cursor size", BTreeSet::new()),
    ("accent-color", "Accent color", BTreeSet::new()),
  ] {
    if !schema.has_key(key) {
      continue;
    }
    let current = || {
      if key == "cursor-size" {
        json!(settings.int(key))
      } else {
        json!(settings.string(key).as_str())
      }
    };
    let options = if key == "cursor-size" {
      let mut sizes = BTreeSet::from([16, 20, 24, 28, 32, 36, 48, 64]);
      sizes.insert(settings.int(key));
      json!(sizes)
    } else {
      if key == "accent-color" {
        let range = schema
          .key(key)
          .range()
          .child_value(1)
          .as_variant()
          .ok_or("Unsupported accent range.")?;
        strings.extend(range.get::<Vec<String>>().unwrap_or_default());
      }
      strings.insert(settings.string(key).to_string());
      json!(strings)
    };
    let writable = settings.is_writable(key);
    if action == "set" && args["key"] == key {
      if !writable || !options.as_array().unwrap().contains(&args["value"]) {
        return Err("Option unavailable.".into());
      }
      save(&settings, key, &args["value"])?;
    }
    choices.push(
      json!({"key":key,"label":label,"options":options,"current":current(),"writable":writable}),
    );
  }
  Ok(json!({"mode":mode,"choices":choices}))
}
